// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Envío opcional y seudónimo de las búsquedas guardadas (RF-10, AD-16). La cola lee las pendientes
// del almacén, las agrupa en lotes que el servidor admite (20 búsquedas y menos de 2 MB) y marca
// como enviadas las que el servidor confirma. Sin red o con el servidor caído no se pierde nada:
// siguen pendientes y se reintenta más tarde, cada vez con más espera.
//
//   200  → enviadas (las «repetidas» ya estaban en el servidor: también se dan por enviadas).
//   401  → el token no vale: se borra del llavero, se registra una instalación nueva y se reintenta
//          una vez.
//   413  → el lote se parte por la mitad; una búsqueda sola que no cabe queda como rechazada.
//   422  → se envían una a una para aislar la que el servidor no admite, que queda rechazada (se
//          conserva en el teléfono y no se reintenta); las demás se envían.
//   429, 5xx, sin red → se deja para más tarde.

import Foundation

/// Modelo de hardware y versión de la app: lo único que la plataforma sabe de una instalación.
public struct DatosDeDispositivo: Equatable, Sendable {
    public var modelo: String
    public var versionApp: String

    public init(modelo: String, versionApp: String) {
        self.modelo = modelo
        self.versionApp = versionApp
    }

    /// Identificador de hardware («iPhone15,3») y versión del paquete («1.0 (1)»).
    public static func actual(bundle: Bundle = .main) -> DatosDeDispositivo {
        var sistema = utsname()
        uname(&sistema)
        let modelo = withUnsafeBytes(of: &sistema.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let compilacion = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return DatosDeDispositivo(modelo: String(modelo.prefix(32)), versionApp: String("\(version) (\(compilacion))".prefix(24)))
    }
}

public enum ResultadoDeEnvio: Equatable, Sendable {
    /// El usuario no ha activado el envío.
    case inactivo
    /// Hay otro envío en marcha o todavía no ha pasado la espera tras un fallo.
    case enEspera
    /// Se ha hablado con el servidor: búsquedas enviadas y rechazadas en esta pasada.
    case hecho(enviadas: Int, rechazadas: Int)
    /// No se pudo completar; lo pendiente sigue pendiente.
    case fallido(ErrorDePlataforma)
}

public enum ResultadoDeSupresion: Equatable, Sendable {
    /// Este teléfono nunca llegó a registrarse en el servidor: no había nada que borrar allí.
    case nadaEnElServidor
    /// El servidor ha borrado la instalación, sus búsquedas y sus eventos.
    case suprimida
    /// El servidor ya no conocía el token (401): se da por borrado.
    case yaSuprimida
}

/// Agrupa búsquedas en lotes que respetan los topes del servidor.
public enum PartidorDeLotes {
    public static let maximoPorLote = 20
    /// Caddy corta en 2 MB; se deja margen para las cabeceras y el envoltorio del lote.
    public static let maximoDeBytes = 1_500_000

    public static func partir(_ sesiones: [SesionGuardada], maximoPorLote: Int = maximoPorLote,
                              maximoDeBytes: Int = maximoDeBytes) -> [[SesionGuardada]] {
        var lotes: [[SesionGuardada]] = [], actual: [SesionGuardada] = [], bytes = 0
        for sesion in sesiones {
            if !actual.isEmpty, actual.count >= maximoPorLote || bytes + sesion.carga.count > maximoDeBytes {
                lotes.append(actual)
                actual = []
                bytes = 0
            }
            actual.append(sesion)
            bytes += sesion.carga.count + 1
        }
        if !actual.isEmpty { lotes.append(actual) }
        return lotes
    }
}

public actor ColaDeEnvio {
    /// Espera tras el primer fallo; se duplica en cada fallo seguido hasta `esperaMaxima`.
    public static let esperaInicial: TimeInterval = 30
    public static let esperaMaxima: TimeInterval = 3600
    /// Búsquedas que se leen del almacén en cada vuelta.
    static let porVuelta = 100

    private let almacen: AlmacenDeMetricas
    private let servicio: ServicioDeMetricas
    private let secretos: AlmacenDeSecretos
    private let dispositivo: DatosDeDispositivo
    private let activo: @Sendable () -> Bool
    private let reloj: @Sendable () -> Date

    private var enviando = false
    private var fallosSeguidos = 0
    private var noAntesDe = Date.distantPast

    public init(almacen: AlmacenDeMetricas, servicio: ServicioDeMetricas, secretos: AlmacenDeSecretos,
                dispositivo: DatosDeDispositivo, activo: @escaping @Sendable () -> Bool,
                reloj: @escaping @Sendable () -> Date = { Date() }) {
        self.almacen = almacen
        self.servicio = servicio
        self.secretos = secretos
        self.dispositivo = dispositivo
        self.activo = activo
        self.reloj = reloj
    }

    /// Envía todo lo pendiente. Se puede llamar cuantas veces se quiera: si no toca, no hace nada.
    public func enviarPendientes() async -> ResultadoDeEnvio {
        guard activo() else { return .inactivo }
        guard !enviando, reloj() >= noAntesDe else { return .enEspera }
        enviando = true
        defer { enviando = false }
        var enviadas = 0, rechazadas = 0
        do {
            while activo() {
                let pendientes = try await almacen.pendientes(limite: Self.porVuelta)
                guard !pendientes.isEmpty else { break }
                for lote in PartidorDeLotes.partir(pendientes) {
                    let (e, r) = try await enviar(lote)
                    enviadas += e
                    rechazadas += r
                }
            }
            fallosSeguidos = 0
            noAntesDe = .distantPast
            return .hecho(enviadas: enviadas, rechazadas: rechazadas)
        } catch let error as ErrorDePlataforma {
            aplazar(por: error)
            return .fallido(error)
        } catch {
            // Fallo del almacén local: no es de la plataforma, pero tampoco se insiste enseguida.
            aplazar(por: .red)
            return .fallido(.red)
        }
    }

    /// Envía un lote y devuelve cuántas búsquedas quedaron enviadas y cuántas rechazadas.
    private func enviar(_ lote: [SesionGuardada], tokenRenovado: Bool = false) async throws -> (Int, Int) {
        let token = try await tokenDeDispositivo()
        do {
            _ = try await servicio.enviarLote(CodificacionDeMetricas.lote(lote.map(\.carga)), token: token)
            try await almacen.marcar(lote.map(\.id), como: .enviada)
            return (lote.count, 0)
        } catch ErrorDePlataforma.noAutorizado where !tokenRenovado {
            secretos.borrar(ClaveDeSecreto.tokenDeDispositivo)
            return try await enviar(lote, tokenRenovado: true)
        } catch ErrorDePlataforma.demasiadoGrande where lote.count > 1 {
            return try await enviarPorPartes([Array(lote.prefix(lote.count / 2)), Array(lote.suffix(from: lote.count / 2))])
        } catch ErrorDePlataforma.rechazado where lote.count > 1 {
            return try await enviarPorPartes(lote.map { [$0] })
        } catch ErrorDePlataforma.demasiadoGrande, ErrorDePlataforma.rechazado {
            try await almacen.marcar(lote.map(\.id), como: .rechazada)
            return (0, lote.count)
        }
    }

    private func enviarPorPartes(_ partes: [[SesionGuardada]]) async throws -> (Int, Int) {
        var enviadas = 0, rechazadas = 0
        for parte in partes {
            let (e, r) = try await enviar(parte)
            enviadas += e
            rechazadas += r
        }
        return (enviadas, rechazadas)
    }

    /// Suprime del servidor la instalación y todo lo enviado con ella (S08, D16) y olvida su token.
    /// Espera a que termine un envío en curso, para que no registre otra instalación a la vez.
    /// El llamante debe haber desactivado antes el envío. Un 401 significa que el servidor ya no
    /// conoce el token (borrado antes o purgado): se da por suprimido.
    public func suprimirInstalacion() async throws -> ResultadoDeSupresion {
        while enviando { try? await Task.sleep(for: .milliseconds(50)) }
        guard let token = secretos.leer(ClaveDeSecreto.tokenDeDispositivo) else { return .nadaEnElServidor }
        do {
            try await servicio.suprimirDispositivo(token: token)
        } catch ErrorDePlataforma.noAutorizado {
            secretos.borrar(ClaveDeSecreto.tokenDeDispositivo)
            return .yaSuprimida
        }
        secretos.borrar(ClaveDeSecreto.tokenDeDispositivo)
        fallosSeguidos = 0
        noAntesDe = .distantPast
        return .suprimida
    }

    /// Escenarios de evaluación del servidor (D17). Usa el token de la instalación (la registra si
    /// aún no lo estaba), así que solo se pide con el envío activado: sin consentimiento no se habla
    /// con el servidor. Con un token que ya no vale se registra otra instalación y se reintenta una vez.
    public func escenarios() async throws -> [EscenarioDeEvaluacion] {
        guard activo() else { throw ErrorDePlataforma.noAutorizado }
        while enviando { try? await Task.sleep(for: .milliseconds(50)) }
        do {
            return try await servicio.escenarios(token: try await tokenDeDispositivo())
        } catch ErrorDePlataforma.noAutorizado {
            secretos.borrar(ClaveDeSecreto.tokenDeDispositivo)
            return try await servicio.escenarios(token: try await tokenDeDispositivo())
        }
    }

    /// Token guardado en el llavero o, si no hay, el de una instalación recién registrada.
    private func tokenDeDispositivo() async throws -> String {
        if let token = secretos.leer(ClaveDeSecreto.tokenDeDispositivo) { return token }
        let token = try await servicio.registrarDispositivo(modelo: dispositivo.modelo, versionApp: dispositivo.versionApp)
        // Si el llavero falla, el token vale para esta pasada y la próxima registrará otra instalación.
        try? secretos.guardar(token, clave: ClaveDeSecreto.tokenDeDispositivo)
        return token
    }

    private func aplazar(por error: ErrorDePlataforma) {
        fallosSeguidos += 1
        var espera = min(Self.esperaInicial * pow(2, Double(fallosSeguidos - 1)), Self.esperaMaxima)
        if case .limite(let pedida?) = error { espera = min(max(espera, pedida), Self.esperaMaxima) }
        noAntesDe = reloj().addingTimeInterval(espera)
    }
}
