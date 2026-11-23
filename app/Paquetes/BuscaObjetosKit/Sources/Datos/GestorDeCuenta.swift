// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Cuenta opcional en la app (RF-14, RF-19; D13). La app funciona entera sin ella (RNF-07).
//  - El token de refresco y el email viven en el llavero (solo este dispositivo, AD-15); el token
//    de acceso (15 min) solo en memoria.
//  - Antes de cada petición se usa el token de acceso si le queda más de un minuto; si no, o si el
//    servidor responde 401, se refresca una vez. Si el refresco responde 401 (caducado, revocado o
//    reutilizado) la sesión se cierra en el teléfono y se pide volver a entrar.
//  - Preferencias: al entrar, si la cuenta ya tenía preferencias guardadas se aplican en el teléfono;
//    si no, se suben las del teléfono. Después, cada cambio se sube (gana la última escritura, S03).
//  - El vocabulario personal (RF-15/RF-19) lo lleva GestorDeVocabulario, que usa esta sesión.

import Foundation
import Observation

extension ClaveDeSecreto {
    public static let refrescoDeCuenta = "cuenta_refresco"
    public static let emailDeCuenta = "cuenta_email"
}

public enum EstadoDeCuenta: Equatable, Sendable {
    /// La versión no tiene plataforma configurada (hasta S06): no se puede crear cuenta.
    case sinPlataforma
    case sinCuenta
    case conectada(email: String)
}

@MainActor
@Observable
public final class GestorDeCuenta {
    public private(set) var estado: EstadoDeCuenta
    /// Hay una petición en marcha (la pantalla desactiva los botones y lo anuncia).
    public private(set) var ocupado = false
    /// Resultado de la última sincronización de preferencias (se muestra en la pantalla de cuenta).
    public private(set) var ultimaSincronizacion: String?

    /// Lo llama el gestor al recibir preferencias de la cuenta, para aplicarlas en el teléfono.
    @ObservationIgnored public var alRecibirPreferencias: ((PreferenciasDeUsuario) -> Void)?
    /// Preferencias actuales del teléfono, para subirlas.
    @ObservationIgnored public var preferenciasLocales: () -> PreferenciasDeUsuario = { .deFabrica }

    /// Vocabulario personal (D13): se avisa al entrar, antes de cerrar la sesión y tras borrar la cuenta.
    @ObservationIgnored var alEntrar: (() async -> Void)?
    @ObservationIgnored var antesDeCerrarSesion: (() async -> Void)?
    @ObservationIgnored var alBorrarCuenta: (() -> Void)?

    @ObservationIgnored let servicio: ServicioDeCuenta?
    @ObservationIgnored private let secretos: AlmacenDeSecretos
    @ObservationIgnored private let reloj: () -> Date
    @ObservationIgnored private var acceso: (token: String, caduca: Date)?
    @ObservationIgnored private var refrescoEnCurso: Task<String, Error>?
    @ObservationIgnored private var subidaPendiente: Task<Void, Never>?

    /// - Parameter servicio: nil si no hay plataforma configurada.
    public init(servicio: ServicioDeCuenta?, secretos: AlmacenDeSecretos, reloj: @escaping () -> Date = { Date() }) {
        self.servicio = servicio
        self.secretos = secretos
        self.reloj = reloj
        if servicio == nil {
            estado = .sinPlataforma
        } else if secretos.leer(ClaveDeSecreto.refrescoDeCuenta) != nil, let email = secretos.leer(ClaveDeSecreto.emailDeCuenta) {
            estado = .conectada(email: email)
        } else {
            estado = .sinCuenta
        }
    }

    /// Con la plataforma de Info.plist (o nil si no hay) y el llavero de la app.
    public static func deLaApp() -> GestorDeCuenta {
        let servicio = AjustesDeMetricas.urlDeLaPlataforma().flatMap { ClientePlataforma(base: $0) }
        return GestorDeCuenta(servicio: servicio, secretos: Llavero())
    }

    /// Correo de la cuenta abierta; nil si no hay sesión.
    var emailActual: String? { if case .conectada(let email) = estado { email } else { nil } }

    public var conectada: Bool { if case .conectada = estado { true } else { false } }

    // MARK: - Alta, entrada y salida

    /// - Returns: nil si todo fue bien; si no, el mensaje para el usuario.
    public func crearCuenta(email: String, contrasena: String) async -> String? {
        await entrar(email: email, contrasena: contrasena, alCrear: true)
    }

    public func iniciarSesion(email: String, contrasena: String) async -> String? {
        await entrar(email: email, contrasena: contrasena, alCrear: false)
    }

    private func entrar(email: String, contrasena: String, alCrear: Bool) async -> String? {
        guard let servicio else { return "Esta versión de la app no tiene servidor configurado." }
        let email = email.trimmingCharacters(in: .whitespaces).lowercased()
        if let error = ValidacionDeCuenta.errorDeEmail(email) { return error }
        if alCrear, let error = ValidacionDeCuenta.errorDeContrasena(contrasena, email: email) { return error }
        if !alCrear, contrasena.isEmpty { return "Escribe tu contraseña." }
        ocupado = true
        defer { ocupado = false }
        do {
            let tokens = alCrear ? try await servicio.crearCuenta(email: email, contrasena: contrasena)
                                 : try await servicio.iniciarSesion(email: email, contrasena: contrasena)
            try guardar(tokens)
            try secretos.guardar(email, clave: ClaveDeSecreto.emailDeCuenta)
            estado = .conectada(email: email)
        } catch let error as Llavero.Error {
            olvidarSesion()
            return "No se ha podido guardar la sesión en el llavero (\(error.estado))."
        } catch {
            return ValidacionDeCuenta.mensaje(error, alCrear: alCrear)
        }
        await alEntrar?()  // primero: descarta el vocabulario de otra cuenta
        await sincronizarAlEntrar()
        return nil
    }

    /// Cierra la sesión en el servidor (si se puede) y siempre en el teléfono.
    public func cerrarSesion() async {
        guard conectada else { return }
        ocupado = true
        defer { ocupado = false }
        await antesDeCerrarSesion?()
        if conectada, let servicio, let token = try? await tokenDeAcceso() {
            try? await servicio.cerrarSesion(acceso: token)
        }
        olvidarSesion()
    }

    /// Borra la cuenta y todo lo asociado en el servidor. Solo cierra la sesión si el servidor lo
    /// confirma: no se dice «borrada» sin estarlo.
    /// - Returns: nil si se borró; si no, el mensaje para el usuario.
    public func borrarCuenta() async -> String? {
        guard conectada, let servicio else { return "No hay ninguna cuenta abierta." }
        ocupado = true
        defer { ocupado = false }
        do {
            try await conAcceso { try await servicio.borrarCuenta(acceso: $0) }
            alBorrarCuenta?()
            olvidarSesion()
            return nil
        } catch {
            if !conectada { return "La sesión había caducado. Vuelve a entrar para borrar la cuenta." }
            return "No se ha podido borrar la cuenta: " + ValidacionDeCuenta.mensaje(error, alCrear: false)
        }
    }

    // MARK: - Preferencias (RF-19)

    /// Sube las preferencias del teléfono un segundo después del último cambio (un deslizador
    /// produce muchos cambios seguidos).
    public func preferenciasCambiadas() {
        guard conectada else { return }
        subidaPendiente?.cancel()
        subidaPendiente = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await self?.subirPreferencias()
        }
    }

    func subirPreferencias() async {
        guard let servicio else { return }
        let preferencias = preferenciasLocales()
        do {
            try await conAcceso { try await servicio.guardarPreferencias(preferencias, acceso: $0) }
            ultimaSincronizacion = "Preferencias guardadas en la cuenta"
        } catch {
            ultimaSincronizacion = "No se han podido guardar las preferencias en la cuenta"
        }
    }

    func sincronizarAlEntrar() async {
        guard let servicio else { return }
        do {
            let remotas = try await conAcceso { try await servicio.leerPreferencias(acceso: $0) }
            if remotas.guardadas {
                alRecibirPreferencias?(remotas.preferencias)
                ultimaSincronizacion = "Preferencias de la cuenta aplicadas"
            } else {
                await subirPreferencias()
            }
        } catch {
            ultimaSincronizacion = "No se han podido leer las preferencias de la cuenta"
        }
    }

    // MARK: - Tokens

    /// Ejecuta la petición con un token de acceso válido; si responde 401, refresca y repite una vez.
    func conAcceso<T: Sendable>(_ peticion: (String) async throws -> T) async throws -> T {
        let token = try await tokenDeAcceso()
        do {
            return try await peticion(token)
        } catch ErrorDePlataforma.noAutorizado {
            acceso = nil
            return try await peticion(try await tokenDeAcceso())
        }
    }

    func tokenDeAcceso() async throws -> String {
        if let acceso, acceso.caduca.timeIntervalSince(reloj()) > 60 { return acceso.token }
        if let refrescoEnCurso { return try await refrescoEnCurso.value }
        guard let servicio, let refresco = secretos.leer(ClaveDeSecreto.refrescoDeCuenta) else {
            olvidarSesion()
            throw ErrorDePlataforma.noAutorizado
        }
        // Un único refresco a la vez: el token es de un solo uso y reutilizarlo cierra la sesión.
        let tarea = Task { @MainActor [weak self] () throws -> String in
            let tokens = try await servicio.refrescar(refresco)
            try self?.guardar(tokens)
            return tokens.tokenAcceso
        }
        refrescoEnCurso = tarea
        defer { refrescoEnCurso = nil }
        do {
            return try await tarea.value
        } catch ErrorDePlataforma.noAutorizado {
            olvidarSesion()
            ultimaSincronizacion = "La sesión ha caducado. Vuelve a iniciar sesión."
            throw ErrorDePlataforma.noAutorizado
        }
    }

    private func guardar(_ tokens: TokensDeCuenta) throws {
        try secretos.guardar(tokens.tokenRefresco, clave: ClaveDeSecreto.refrescoDeCuenta)
        acceso = (tokens.tokenAcceso, reloj().addingTimeInterval(TimeInterval(tokens.caducaEn)))
    }

    private func olvidarSesion() {
        subidaPendiente?.cancel()
        acceso = nil
        secretos.borrar(ClaveDeSecreto.refrescoDeCuenta)
        secretos.borrar(ClaveDeSecreto.emailDeCuenta)
        if servicio != nil { estado = .sinCuenta }
    }
}
