// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Registro de métricas de la app (RF-10, D12): graba cada búsqueda con `GrabadorDeSesion`, la
// guarda en el teléfono al terminar y, solo si el usuario ha activado el envío, la pasa a la cola.
// Guardar no necesita red ni cuenta. El envío está desactivado por defecto (opción del usuario).

import Foundation
import Nucleo
import Observation

/// Preferencia de envío y dirección de la plataforma.
public struct AjustesDeMetricas: @unchecked Sendable {
    public static let claveEnvio = "metricas.envioActivo"
    /// Clave de Info.plist con la dirección de la plataforma (vacía hasta desplegarla, S06).
    public static let clavePlataforma = "PlataformaURL"

    private let preferencias: UserDefaults

    public init(preferencias: UserDefaults = .standard) {
        self.preferencias = preferencias
    }

    /// Desactivado mientras el usuario no lo active.
    public var envioActivo: Bool {
        get { preferencias.bool(forKey: Self.claveEnvio) }
        nonmutating set { preferencias.set(newValue, forKey: Self.claveEnvio) }
    }

    /// Versión del texto informativo aceptado y cuándo (art. 7.1 del RGPD). nil si no hay
    /// consentimiento vigente: nunca dado o retirado.
    public var consentimiento: (version: String, fecha: Date)? {
        get {
            guard let version = preferencias.string(forKey: Self.claveVersion),
                  let fecha = preferencias.object(forKey: Self.claveFecha) as? Date else { return nil }
            return (version, fecha)
        }
        nonmutating set {
            preferencias.set(newValue?.version, forKey: Self.claveVersion)
            preferencias.set(newValue?.fecha, forKey: Self.claveFecha)
        }
    }

    /// Escenario de evaluación elegido (D17): se recuerda entre arranques, para que una tanda de
    /// pruebas de V05 no pierda la etiqueta si la app se cierra.
    public var escenario: EscenarioDeEvaluacion? {
        get {
            guard let id = preferencias.object(forKey: Self.claveEscenarioID) as? Int,
                  let nombre = preferencias.string(forKey: Self.claveEscenarioNombre) else { return nil }
            return EscenarioDeEvaluacion(id: id, nombre: nombre)
        }
        nonmutating set {
            preferencias.set(newValue?.id, forKey: Self.claveEscenarioID)
            preferencias.set(newValue?.nombre, forKey: Self.claveEscenarioNombre)
        }
    }

    static let claveEscenarioID = "metricas.escenario.id"
    static let claveEscenarioNombre = "metricas.escenario.nombre"
    static let claveVersion = "metricas.consentimiento.version"
    static let claveFecha = "metricas.consentimiento.fecha"

    public static func urlDeLaPlataforma(bundle: Bundle = .main) -> URL? {
        #if DEBUG
        // Solo en compilaciones de desarrollo: `-PlataformaURL http://127.0.0.1:8000` al lanzar la app
        // en el simulador para probar cuenta y métricas contra la API local (D13).
        if let texto = UserDefaults.standard.string(forKey: clavePlataforma), let url = URL(string: texto) { return url }
        #endif
        guard let texto = bundle.object(forInfoDictionaryKey: clavePlataforma) as? String,
              !texto.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return URL(string: texto.trimmingCharacters(in: .whitespaces))
    }
}

/// Lo que la pantalla muestra de las métricas.
public struct EstadoDeMetricas: Equatable, Sendable {
    public var recuento = RecuentoDeMetricas()
    /// Resumen de la última búsqueda guardada.
    public var ultimaBusqueda: String?
    /// Resultado del último intento de envío.
    public var ultimoEnvio: String?
}

@MainActor
@Observable
public final class RegistroDeMetricasLocal: RegistroDeMetricas {
    public private(set) var estado = EstadoDeMetricas()
    /// La última búsqueda terminada, tal como se ha guardado (medición de resistencia, V01).
    public private(set) var ultimaSesion: SesionDeMetricas?
    /// Hay plataforma configurada a la que enviar.
    public let envioDisponible: Bool
    /// Escenario de evaluación con el que se etiquetan las búsquedas que empiecen (V05, D17); nil
    /// fuera de las pruebas. Se cambia con `elegirEscenario(_:)`.
    public private(set) var escenario: EscenarioDeEvaluacion? {
        didSet { ajustes.escenario = escenario }
    }
    /// Escenarios leídos del servidor la última vez (`cargarEscenarios()`).
    public private(set) var escenariosDisponibles: [EscenarioDeEvaluacion] = []
    /// Envío opcional de las métricas (desactivado por defecto). Al activarlo se envía lo pendiente.
    /// Se cambia con `activarEnvio(aceptando:)` y `desactivarEnvio()` (D16: solo con consentimiento).
    public private(set) var envioActivo: Bool {
        didSet {
            ajustes.envioActivo = envioActivo
            if envioActivo { enviarPendientes() }
        }
    }
    /// Hay un borrado de métricas en marcha.
    public private(set) var borrando = false

    @ObservationIgnored private let almacen: AlmacenDeMetricas?
    @ObservationIgnored private let cola: ColaDeEnvio?
    @ObservationIgnored private let ajustes: AjustesDeMetricas
    @ObservationIgnored private let reloj: () -> TimeInterval
    @ObservationIgnored private let fecha: () -> Date
    @ObservationIgnored private var grabador: GrabadorDeSesion?
    @ObservationIgnored private var cronometro = RelojDeBusqueda(inicio: 0)
    /// Última tarea de guardado: las pruebas la esperan; la app no.
    @ObservationIgnored public private(set) var guardado: Task<Void, Never>?

    /// - Parameters:
    ///   - almacen: nil si no se pudo abrir (la app sigue funcionando sin registrar).
    ///   - cola: nil si no hay plataforma configurada.
    ///   - reloj: segundos de un reloj que no retrocede (los tiempos de los eventos).
    public init(almacen: AlmacenDeMetricas?, cola: ColaDeEnvio?, ajustes: AjustesDeMetricas = AjustesDeMetricas(),
                reloj: @escaping () -> TimeInterval = { RegistroDeMetricasLocal.segundosContinuos() },
                fecha: @escaping () -> Date = { Date() }) {
        self.almacen = almacen
        self.cola = cola
        self.ajustes = ajustes
        self.reloj = reloj
        self.fecha = fecha
        envioDisponible = cola != nil
        escenario = ajustes.escenario
        // Solo sigue activo si se aceptó el texto informativo vigente (D16). Un envío activado antes
        // de que existiera el texto, o con una versión anterior, se desactiva y hay que volver a aceptarlo.
        envioActivo = ajustes.envioActivo && ajustes.consentimiento?.version == TextoDePrivacidad.version
        guardado = Task { [weak self, almacen] in
            // Búsquedas que quedaron abiertas porque iOS cerró la app en segundo plano.
            try? await almacen?.recuperarAbiertas()
            await self?.actualizarRecuento()
        }
    }

    // MARK: - RegistroDeMetricas

    public func iniciarBusqueda(_ consulta: ConsultaDeObjeto, preparacion: [EtapaDeLatencia: Double]) {
        finalizarBusqueda(.cancelado)
        cronometro = RelojDeBusqueda(inicio: reloj())
        var nuevo = GrabadorDeSesion(inicio: fecha(), consulta: consulta, escenarioID: escenario?.id)
        for (etapa, ms) in preparacion { nuevo.latencia(etapa, milisegundos: ms) }
        grabador = nuevo
    }

    public func registrarLatencia(_ etapa: EtapaDeLatencia, milisegundos: Double) {
        grabador?.latencia(etapa, milisegundos: milisegundos)
    }

    public func registrarFotograma(_ medidas: MedidasDeFotograma) {
        grabador?.fotograma(medidas, t: cronometro.activo(reloj()))
    }

    public func registrarAviso(_ estado: EstadoObstaculo) {
        grabador?.aviso(nivel: estado.nivel, clase: estado.pegadoACamara ? "pegado" : estado.tipo,
                        distancia: estado.distancia, t: cronometro.activo(reloj()))
    }

    public func registrarVerificacionVisual(_ veredicto: VeredictoVisual, conDeteccion: Bool, milisegundos: Double) {
        grabador?.verificacionVisual(veredicto, conDeteccion: conDeteccion, milisegundos: milisegundos,
                                     t: cronometro.activo(reloj()))
    }

    public func pausarBusqueda() {
        guard let grabador, !cronometro.enPausa else { return }
        cronometro.pausar(reloj())
        // Copia cerrada como cancelada; el grabador sigue abierto por si la búsqueda continúa.
        var copia = grabador
        let sesion = copia.cerrar(resultado: .cancelado, t: cronometro.activo(reloj()))
        let anterior = guardado
        guardado = Task { [almacen] in
            await anterior?.value
            try? await almacen?.guardarAbierta(sesion)
        }
    }

    public func reanudarBusqueda() { cronometro.reanudar(reloj()) }

    public func esperarGuardado() async { await guardado?.value }

    /// Segundos de un reloj que no retrocede y cuenta también con el dispositivo dormido.
    public nonisolated static func segundosContinuos() -> TimeInterval {
        Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
    }

    public func finalizarBusqueda(_ resultado: ResultadoBusqueda) {
        guard var abierto = grabador else { return }
        grabador = nil
        let sesion = abierto.cerrar(resultado: resultado, t: cronometro.activo(reloj()))
        estado.ultimaBusqueda = Self.resumen(sesion)
        ultimaSesion = sesion
        let anterior = guardado
        guardado = Task { [weak self, almacen] in
            await anterior?.value  // en orden: una búsqueda no adelanta a la anterior
            try? await almacen?.guardar(sesion)
            await self?.actualizarRecuento()
            await self?.enviar()
        }
    }

    // MARK: - Consentimiento y supresión (D16)

    /// Activa el envío tras mostrar el texto informativo de la versión `version` y que el usuario lo
    /// acepte. Se guarda qué versión aceptó y cuándo.
    public func activarEnvio(aceptando version: String) {
        guard envioDisponible else { return }
        ajustes.consentimiento = (version, fecha())
        envioActivo = true
    }

    /// Retira el consentimiento: no se envía nada más. Lo ya enviado se borra con `borrarMisMetricas`.
    public func desactivarEnvio() {
        ajustes.consentimiento = nil
        envioActivo = false
    }

    /// Borra las métricas del servidor (si llegaron a enviarse) y del teléfono. Primero retira el
    /// consentimiento, para que ningún envío se cruce con el borrado. Si el servidor no responde,
    /// no se borra nada del teléfono (se puede reintentar) y devuelve el motivo para decírselo al
    /// usuario; nil si todo quedó borrado.
    public func borrarMisMetricas() async -> String? {
        guard !borrando else { return nil }
        borrando = true
        defer { borrando = false }
        desactivarEnvio()
        await guardado?.value
        if let cola {
            do {
                _ = try await cola.suprimirInstalacion()
            } catch let error as ErrorDePlataforma {
                return "No se han podido borrar del servidor (\(Self.motivo(error))). Inténtalo de nuevo más tarde; el envío queda desactivado."
            } catch {
                return "No se han podido borrar del servidor. Inténtalo de nuevo más tarde; el envío queda desactivado."
            }
        }
        do {
            try await almacen?.borrarTodo()
        } catch {
            return "Se han borrado del servidor, pero no del teléfono. Inténtalo de nuevo."
        }
        estado = EstadoDeMetricas()
        await actualizarRecuento()
        return nil
    }

    // MARK: - Evaluación (D17)

    /// Etiqueta con este escenario las búsquedas que empiecen a partir de ahora (nil: ninguno). La
    /// búsqueda en curso conserva el suyo.
    public func elegirEscenario(_ nuevo: EscenarioDeEvaluacion?) {
        escenario = nuevo
    }

    /// Lee del servidor los escenarios de evaluación. Necesita el envío activado (usa el token de
    /// la instalación). Devuelve el motivo si no se pudo, para decírselo al usuario; nil si fue bien.
    /// Si el escenario elegido ya no existe en el servidor se quita, porque el servidor rechazaría
    /// las búsquedas etiquetadas con él.
    public func cargarEscenarios() async -> String? {
        guard let cola else { return "Esta versión de la app no tiene servidor." }
        guard envioActivo else { return "Activa antes el envío de métricas en Privacidad." }
        do {
            escenariosDisponibles = try await cola.escenarios()
        } catch let error as ErrorDePlataforma {
            return "No se han podido leer los escenarios (\(Self.motivo(error)))."
        } catch {
            return "No se han podido leer los escenarios."
        }
        if let escenario, !escenariosDisponibles.contains(where: { $0.id == escenario.id }) {
            self.escenario = nil
            return "El escenario «\(escenario.nombre)» ya no existe en el servidor; se ha quitado."
        }
        return nil
    }

    /// Escribe en un fichero JSON todas las búsquedas guardadas en el teléfono (enviadas o no) y
    /// devuelve su dirección para compartirlo. nil si no hay almacén.
    public func exportar(versionApp: String) async throws -> URL? {
        guard let almacen else { return nil }
        await guardado?.value
        let exportacion = ExportacionDeMetricas(sesiones: try await almacen.todas(), exportado: fecha(), versionApp: versionApp)
        return try exportacion.escribir()
    }

    // MARK: - Envío

    /// Intenta enviar lo pendiente (al activar el envío y cada vez que la app vuelve a primer plano).
    public func enviarPendientes() {
        Task { [weak self] in await self?.enviar() }
    }

    private func enviar() async {
        guard let cola, envioActivo else { return }
        switch await cola.enviarPendientes() {
        case .inactivo, .enEspera: break
        case .hecho(let enviadas, let rechazadas):
            if enviadas + rechazadas > 0 {
                estado.ultimoEnvio = "enviadas \(enviadas)" + (rechazadas > 0 ? ", rechazadas \(rechazadas)" : "")
            }
        case .fallido(let error):
            estado.ultimoEnvio = "sin enviar (\(Self.motivo(error))); se reintentará"
        }
        await actualizarRecuento()
    }

    private func actualizarRecuento() async {
        if let recuento = try? await almacen?.recuento() { estado.recuento = recuento }
    }

    // MARK: - Textos

    static func motivo(_ error: ErrorDePlataforma) -> String {
        switch error {
        case .red: return "sin conexión"
        case .limite: return "demasiados envíos"
        case .noAutorizado: return "instalación no reconocida"
        case .servidor(let estado): return "error \(estado) del servidor"
        case .rechazado, .demasiadoGrande, .conflicto: return "datos no admitidos"
        }
    }

    /// «cancelado en 18,4 s · 28,5 fot/s · señal p95 41 ms»
    static func resumen(_ sesion: SesionDeMetricas) -> String {
        var partes = [String(format: "%@ en %.1f s", sesion.resultado.rawValue, Double(sesion.duracionMs) / 1000)]
        if let fps = sesion.fpsMedio { partes.append(String(format: "%.1f fot/s", fps)) }
        if let p95 = sesion.latencia(.total)?.datos["p95_ms"]?.numero {
            partes.append(String(format: "señal p95 %.0f ms", p95))
        }
        return partes.joined(separator: " · ")
    }
}

public extension RegistroDeMetricasLocal {
    /// Registro de la app: almacén en disco, token en el llavero y la plataforma de Info.plist.
    /// Si el almacén no se puede abrir, la app funciona igual y no registra.
    static func deLaApp(bundle: Bundle = .main) -> RegistroDeMetricasLocal {
        let almacen = try? AlmacenSwiftData.enDisco()
        let ajustes = AjustesDeMetricas()
        var cola: ColaDeEnvio?
        if let almacen, let url = AjustesDeMetricas.urlDeLaPlataforma(bundle: bundle), let cliente = ClientePlataforma(base: url) {
            cola = ColaDeEnvio(almacen: almacen, servicio: cliente, secretos: Llavero(),
                               dispositivo: .actual(bundle: bundle), activo: { ajustes.envioActivo })
        }
        return RegistroDeMetricasLocal(almacen: almacen, cola: cola, ajustes: ajustes)
    }
}
