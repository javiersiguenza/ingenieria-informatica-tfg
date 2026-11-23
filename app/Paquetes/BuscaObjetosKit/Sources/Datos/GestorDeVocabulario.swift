// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Vocabulario personal en el teléfono y su sincronización con la cuenta (RF-15, RF-19; D13).
//  - Se guarda primero en el teléfono (SwiftData, AD-12): crear, cambiar y borrar funcionan sin red.
//  - Cada objeto cambiado queda pendiente y cada borrado deja una marca hasta que el servidor lo
//    confirma. Sincronizar = borrar lo marcado, subir lo pendiente y bajar la lista: lo que no está
//    pendiente queda igual que en la cuenta (gana la última escritura, S03).
//  - El vocabulario pertenece a una cuenta. Al cerrar la sesión se borra del teléfono, salvo que quede
//    algo sin subir; si entra otra cuenta se borra siempre.

import Foundation
import Nucleo
import Observation
import SwiftData

public struct EstadoDeVocabulario: Equatable, Sendable {
    /// Correo de la cuenta a la que pertenece; nil si se creó sin plataforma configurada.
    public var propietario: String?
    public var objetos: [ObjetoPersonal] = []
    public var pendientes: Set<UUID> = []
    public var borrados: Set<UUID> = []

    public init() {}

    public var hayCambiosSinSubir: Bool { !pendientes.isEmpty || !borrados.isEmpty }
}

@MainActor
public protocol AlmacenDeVocabulario {
    func leer() throws -> EstadoDeVocabulario
    /// Sustituye todo lo guardado, en una sola transacción.
    func guardar(_ estado: EstadoDeVocabulario) throws
}

@Model
final class ObjetoGuardado {
    @Attribute(.unique) var id: UUID
    var alias: String
    var descripcionEn: String
    var pendiente: Bool
    /// Borrado en el teléfono y aún no en la cuenta (sin alias ni descripción).
    var borrado: Bool
    var propietario: String?

    init(id: UUID, alias: String, descripcionEn: String, pendiente: Bool, borrado: Bool, propietario: String?) {
        self.id = id
        self.alias = alias
        self.descripcionEn = descripcionEn
        self.pendiente = pendiente
        self.borrado = borrado
        self.propietario = propietario
    }
}

@MainActor
public final class AlmacenDeVocabularioSwiftData: AlmacenDeVocabulario {
    private let contenedor: ModelContainer
    private var contexto: ModelContext { contenedor.mainContext }

    /// - Parameter carpeta: nil para «Application Support/Vocabulario», fuera de la copia de iCloud.
    public init(carpeta: URL? = nil) throws {
        let base = try carpeta ?? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                          appropriateFor: nil, create: true)
        var directorio = base.appendingPathComponent("Vocabulario", isDirectory: true)
        try FileManager.default.createDirectory(at: directorio, withIntermediateDirectories: true)
        var valores = URLResourceValues()
        valores.isExcludedFromBackup = true
        try? directorio.setResourceValues(valores)
        contenedor = try ModelContainer(for: ObjetoGuardado.self, configurations:
            ModelConfiguration("vocabulario", url: directorio.appendingPathComponent("vocabulario.store")))
        contexto.autosaveEnabled = false
    }

    public func leer() throws -> EstadoDeVocabulario {
        var estado = EstadoDeVocabulario()
        for fila in try contexto.fetch(FetchDescriptor<ObjetoGuardado>()) {
            estado.propietario = fila.propietario
            if fila.borrado {
                estado.borrados.insert(fila.id)
            } else {
                estado.objetos.append(ObjetoPersonal(id: fila.id, alias: fila.alias, descripcionEn: fila.descripcionEn))
                if fila.pendiente { estado.pendientes.insert(fila.id) }
            }
        }
        return estado
    }

    public func guardar(_ estado: EstadoDeVocabulario) throws {
        do {
            var filas = Dictionary(uniqueKeysWithValues: try contexto.fetch(FetchDescriptor<ObjetoGuardado>()).map { ($0.id, $0) })
            func poner(_ id: UUID, _ alias: String, _ descripcion: String, pendiente: Bool, borrado: Bool) {
                if let fila = filas.removeValue(forKey: id) {
                    fila.alias = alias
                    fila.descripcionEn = descripcion
                    fila.pendiente = pendiente
                    fila.borrado = borrado
                    fila.propietario = estado.propietario
                } else {
                    contexto.insert(ObjetoGuardado(id: id, alias: alias, descripcionEn: descripcion, pendiente: pendiente,
                                                   borrado: borrado, propietario: estado.propietario))
                }
            }
            for o in estado.objetos {
                poner(o.id, o.alias, o.descripcionEn, pendiente: estado.pendientes.contains(o.id), borrado: false)
            }
            for id in estado.borrados { poner(id, "", "", pendiente: false, borrado: true) }
            for sobrante in filas.values { contexto.delete(sobrante) }
            try contexto.save()
        } catch {
            contexto.rollback()
            throw error
        }
    }
}

@MainActor
@Observable
public final class GestorDeVocabulario {
    /// Objetos del usuario, por orden alfabético de alias.
    public private(set) var objetos: [ObjetoPersonal] = []
    /// Resultado de la última sincronización, para la pantalla (nil si no hay nada que decir).
    public private(set) var aviso: String?

    private var estado: EstadoDeVocabulario { didSet { ordenar() } }
    @ObservationIgnored private let almacen: AlmacenDeVocabulario?
    @ObservationIgnored private let cuenta: GestorDeCuenta
    @ObservationIgnored private var enCurso: Task<Void, Never>?
    @ObservationIgnored private var repetir = false
    @ObservationIgnored private var programada: Task<Void, Never>?

    /// - Parameter almacen: nil si no se pudo abrir; el vocabulario no se puede usar.
    public init(almacen: AlmacenDeVocabulario?, cuenta: GestorDeCuenta) {
        self.almacen = almacen
        self.cuenta = cuenta
        estado = EstadoDeVocabulario()
        if let leido = try? almacen?.leer() { estado = leido }
        ordenar()
        cuenta.alEntrar = { [weak self] in await self?.sincronizar() }
        cuenta.antesDeCerrarSesion = { [weak self] in await self?.prepararCierre() }
        cuenta.alBorrarCuenta = { [weak self] in self?.vaciar() }
    }

    public static func deLaApp(cuenta: GestorDeCuenta) -> GestorDeVocabulario {
        GestorDeVocabulario(almacen: try? AlmacenDeVocabularioSwiftData(), cuenta: cuenta)
    }

    public var pendienteDeSubir: Bool { estado.hayCambiosSinSubir }

    // MARK: - Cambios del usuario

    /// Crea o cambia un objeto. Los nombres los comprueba antes el extractor de voz.
    /// - Returns: nil si se guardó en el teléfono; si no, el mensaje para el usuario.
    @discardableResult
    public func guardar(_ objeto: ObjetoPersonal) -> String? {
        let objeto = ObjetoPersonal(id: objeto.id, alias: ObjetoPersonal.limpiar(objeto.alias),
                                    descripcionEn: ObjetoPersonal.limpiar(objeto.descripcionEn))
        guard !ObjetoPersonal.clave(objeto.alias).isEmpty, !objeto.descripcionEn.isEmpty else { return "Falta el nombre o la descripción." }
        guard objeto.alias.unicodeScalars.count <= ObjetoPersonal.longitudAlias,
              objeto.descripcionEn.unicodeScalars.count <= ObjetoPersonal.longitudDescripcion else {
            return "El nombre o la descripción son demasiado largos."
        }
        let clave = ObjetoPersonal.clave(objeto.alias)
        if estado.objetos.contains(where: { $0.id != objeto.id && ObjetoPersonal.clave($0.alias) == clave }) {
            return "Ya tienes un objeto llamado \(objeto.alias)."
        }
        var nuevo = estado
        if let i = nuevo.objetos.firstIndex(where: { $0.id == objeto.id }) {
            nuevo.objetos[i] = objeto
        } else {
            guard nuevo.objetos.count < ObjetoPersonal.maximo else { return "Ya tienes \(ObjetoPersonal.maximo) objetos guardados. Borra alguno." }
            nuevo.objetos.append(objeto)
        }
        nuevo.pendientes.insert(objeto.id)
        if nuevo.propietario == nil { nuevo.propietario = cuenta.emailActual }
        guard aplicar(nuevo) else { return "No se ha podido guardar en el teléfono." }
        programar()
        return nil
    }

    @discardableResult
    public func borrar(_ id: UUID) -> String? {
        guard estado.objetos.contains(where: { $0.id == id }) else { return nil }
        var nuevo = estado
        nuevo.objetos.removeAll { $0.id == id }
        nuevo.pendientes.remove(id)
        // Aunque no conste como subido, una subida anterior pudo llegar al servidor sin confirmarse.
        nuevo.borrados.insert(id)
        guard aplicar(nuevo) else { return "No se ha podido borrar del teléfono." }
        programar()
        return nil
    }

    // MARK: - Sincronización

    /// Sincroniza ahora; si ya hay una en marcha, espera a que termine y recoja también lo nuevo.
    public func sincronizar() async {
        if let enCurso {
            repetir = true
            await enCurso.value
            return
        }
        let tarea = Task { @MainActor in
            repeat {
                repetir = false
                await unaVuelta()
            } while repetir
            enCurso = nil
        }
        enCurso = tarea
        await tarea.value
    }

    private func programar() {
        programada?.cancel()
        programada = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await self?.sincronizar()
        }
    }

    private struct CuentaCambiada: Error {}

    /// Repite la petición con la sesión de `email`; si entretanto la sesión es otra, no se hace.
    private func pedir<T: Sendable>(_ email: String, _ peticion: (ServicioDeCuenta, String) async throws -> T) async throws -> T {
        guard let servicio = cuenta.servicio else { throw CuentaCambiada() }
        let resultado = try await cuenta.conAcceso { token in
            guard self.cuenta.emailActual == email else { throw CuentaCambiada() }
            return try await peticion(servicio, token)
        }
        guard cuenta.emailActual == email, estado.propietario == email else { throw CuentaCambiada() }
        return resultado
    }

    private func unaVuelta() async {
        guard almacen != nil, let email = cuenta.emailActual else { return }
        if estado.propietario != email {
            // Sin propietario: creado sin plataforma, pasa a la cuenta. De otra cuenta: se descarta.
            var nuevo = estado.propietario == nil ? estado : EstadoDeVocabulario()
            nuevo.propietario = email
            guard aplicar(nuevo) else { return }
        }
        var problema: String?
        do {
            for id in estado.borrados {
                try await pedir(email) { try await $0.borrarObjeto(id, acceso: $1) }
                var nuevo = estado
                nuevo.borrados.remove(id)
                guard aplicar(nuevo) else { return }
            }
            for id in estado.pendientes {
                if let p = try await subir(id, email: email) { problema = p }
            }
            let remotos = try await pedir(email) { try await $0.leerVocabulario(acceso: $1) }
            var nuevo = estado
            // Lo pendiente es más nuevo que lo leído; lo marcado como borrado no vuelve.
            let locales = nuevo.objetos.filter { nuevo.pendientes.contains($0.id) }
            let conservados = Set(locales.map(\.id))
            nuevo.objetos = locales + remotos.filter { !conservados.contains($0.id) && !nuevo.borrados.contains($0.id) }
            guard aplicar(nuevo) else { return }
            aviso = problema ?? (nuevo.hayCambiosSinSubir ? nil : "Tus objetos están guardados en la cuenta")
        } catch is CuentaCambiada {
            return
        } catch {
            aviso = estado.hayCambiosSinSubir
                ? "Hay cambios sin guardar en la cuenta. Se subirán cuando haya conexión."
                : "No se ha podido comprobar la cuenta. Tus objetos siguen en el teléfono."
        }
    }

    /// Sube un objeto pendiente. Solo lanza errores pasajeros (red, sesión…).
    /// - Returns: nil si se subió; si el servidor no lo admite, por qué (queda solo en el teléfono).
    private func subir(_ id: UUID, email: String) async throws -> String? {
        // Cuatro intentos bastan para cambiar el nombre o el identificador si chocan con otros.
        var actual = id
        for _ in 0..<4 {
            guard let objeto = estado.objetos.first(where: { $0.id == actual }) else { return nil }
            do {
                try await pedir(email) { try await $0.guardarObjeto(objeto, acceso: $1) }
                // Si el usuario lo ha cambiado mientras se subía, sigue pendiente.
                if estado.objetos.contains(objeto) {
                    var nuevo = estado
                    nuevo.pendientes.remove(actual)
                    aplicar(nuevo)
                }
                return nil
            } catch ErrorDePlataforma.conflicto(let codigo) where codigo == "alias_en_uso" || codigo == "identificador_en_uso" {
                guard cuenta.emailActual == email, estado.propietario == email else { throw CuentaCambiada() }
                var nuevo = estado
                guard let i = nuevo.objetos.firstIndex(where: { $0.id == actual }) else { return nil }
                if codigo == "alias_en_uso" {
                    // Otro teléfono usó ese nombre: no se pierde ninguno, este pasa a «… 2».
                    nuevo.objetos[i].alias = aliasLibre(nuevo.objetos[i].alias)
                } else {
                    nuevo.pendientes.remove(actual)
                    actual = UUID()
                    nuevo.objetos[i].id = actual
                    nuevo.pendientes.insert(actual)
                }
                guard aplicar(nuevo) else { return "No se ha podido guardar en el teléfono." }
            } catch ErrorDePlataforma.conflicto(let codigo) where codigo == "vocabulario_lleno" {
                return "La cuenta no admite más objetos. «\(objeto.alias)» queda solo en este teléfono."
            } catch ErrorDePlataforma.rechazado {
                return "La cuenta no admite «\(objeto.alias)». Queda solo en este teléfono."
            }
        }
        return "No se ha podido subir un objeto a la cuenta."
    }

    private func aliasLibre(_ alias: String) -> String {
        let usados = Set(estado.objetos.map { ObjetoPersonal.clave($0.alias) })
        // Se recorta para que quepa el número.
        let base = String(String.UnicodeScalarView(alias.unicodeScalars.prefix(ObjetoPersonal.longitudAlias - 4)))
        for n in 2...(ObjetoPersonal.maximo + 2) where !usados.contains(ObjetoPersonal.clave("\(base) \(n)")) {
            return "\(base) \(n)"
        }
        return base
    }

    private func prepararCierre() async {
        await sincronizar()
        if !estado.hayCambiosSinSubir { vaciar() }
    }

    private func vaciar() {
        programada?.cancel()
        aviso = nil
        aplicar(EstadoDeVocabulario())
    }

    @discardableResult
    private func aplicar(_ nuevo: EstadoDeVocabulario) -> Bool {
        guard let almacen, (try? almacen.guardar(nuevo)) != nil else { return false }
        estado = nuevo
        return true
    }

    private func ordenar() {
        let espanol = Locale(identifier: "es_ES")
        objetos = estado.objetos.sorted {
            $0.alias.compare($1.alias, options: [.caseInsensitive, .diacriticInsensitive], locale: espanol) == .orderedAscending
        }
    }
}
