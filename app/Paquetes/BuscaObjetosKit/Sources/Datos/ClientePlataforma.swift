// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Cliente de las rutas de métricas de la plataforma (arquitectura.md §8.2, servidor/README.md):
// registro anónimo de la instalación, envío de lotes y supresión. Solo usa el token de
// dispositivo: ninguna petición lleva datos de la cuenta (AD-16). Las rutas de la cuenta (D13)
// están en ClienteDeCuenta.swift y usan solo el token de acceso.

import Foundation

public enum ErrorDePlataforma: Error, Equatable, Sendable {
    /// 401: el token de dispositivo ya no vale (la instalación se suprimió o no existe).
    case noAutorizado
    /// 422: el servidor no admite lo enviado (`datos_invalidos`, `escenario_desconocido`…).
    case rechazado(codigo: String)
    /// 409: conflicto (`email_en_uso`…).
    case conflicto(codigo: String)
    /// 413: el cuerpo supera el tope del servidor (2 MB).
    case demasiadoGrande
    /// 429: demasiadas peticiones; segundos que pide esperar el servidor, si lo dice.
    case limite(reintentarEn: TimeInterval?)
    /// Otro código de estado (5xx, 404…).
    case servidor(estado: Int)
    /// Sin conexión, tiempo agotado o respuesta ilegible.
    case red
}

public struct RespuestaDeLote: Codable, Equatable, Sendable {
    public var aceptadas: Int
    public var repetidas: Int

    public init(aceptadas: Int, repetidas: Int) {
        self.aceptadas = aceptadas
        self.repetidas = repetidas
    }
}

/// Escenario de las pruebas de evaluación (V05), dado de alta por el supervisor en el servidor.
public struct EscenarioDeEvaluacion: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var nombre: String

    public init(id: Int, nombre: String) {
        self.id = id
        self.nombre = nombre
    }
}

public protocol ServicioDeMetricas: Sendable {
    /// Registra la instalación y devuelve su token de dispositivo (solo se entrega aquí).
    func registrarDispositivo(modelo: String, versionApp: String) async throws -> String
    /// Envía un lote ya codificado (`CodificacionDeMetricas.lote`).
    func enviarLote(_ cuerpo: Data, token: String) async throws -> RespuestaDeLote
    /// Borra del servidor la instalación con todas sus búsquedas (D16).
    func suprimirDispositivo(token: String) async throws
    /// Escenarios de evaluación con los que se pueden etiquetar las búsquedas (D17).
    func escenarios(token: String) async throws -> [EscenarioDeEvaluacion]
}

public struct ClientePlataforma: ServicioDeMetricas {
    let base: URL
    let sesion: URLSession

    /// Sesión sin caché, sin cookies y con esperas cortas: las métricas nunca bloquean la app.
    public static var sesionPorDefecto: URLSession {
        let configuracion = URLSessionConfiguration.ephemeral
        configuracion.timeoutIntervalForRequest = 15
        configuracion.timeoutIntervalForResource = 60
        configuracion.httpCookieStorage = nil
        configuracion.urlCache = nil
        configuracion.waitsForConnectivity = false
        return URLSession(configuration: configuracion)
    }

    /// - Returns: nil si la dirección no es HTTPS (RNF-09). Solo se admite HTTP hacia el propio
    ///   equipo (`localhost`, `127.0.0.1`), que es como se prueba contra la API de desarrollo.
    public init?(base: URL, sesion: URLSession = ClientePlataforma.sesionPorDefecto) {
        let local = ["localhost", "127.0.0.1", "::1"].contains(base.host ?? "")
        guard base.scheme == "https" || (base.scheme == "http" && local), base.host != nil else { return nil }
        self.base = base
        self.sesion = sesion
    }

    public func registrarDispositivo(modelo: String, versionApp: String) async throws -> String {
        struct Alta: Encodable { let modelo: String; let version_app: String }
        struct Registro: Decodable { let token_dispositivo: String }
        let cuerpo = try JSONEncoder().encode(Alta(modelo: modelo, version_app: versionApp))
        let datos = try await pedir("POST", "v1/dispositivos", cuerpo: cuerpo, token: nil)
        guard let registro = try? JSONDecoder().decode(Registro.self, from: datos) else { throw ErrorDePlataforma.red }
        return registro.token_dispositivo
    }

    public func enviarLote(_ cuerpo: Data, token: String) async throws -> RespuestaDeLote {
        let datos = try await pedir("POST", "v1/metricas/lotes", cuerpo: cuerpo, token: token)
        guard let respuesta = try? JSONDecoder().decode(RespuestaDeLote.self, from: datos) else { throw ErrorDePlataforma.red }
        return respuesta
    }

    public func suprimirDispositivo(token: String) async throws {
        _ = try await pedir("DELETE", "v1/dispositivos/yo", cuerpo: nil, token: token)
    }

    public func escenarios(token: String) async throws -> [EscenarioDeEvaluacion] {
        let datos = try await pedir("GET", "v1/escenarios", cuerpo: nil, token: token)
        guard let lista = try? JSONDecoder().decode([EscenarioDeEvaluacion].self, from: datos) else { throw ErrorDePlataforma.red }
        return lista
    }

    func pedir(_ metodo: String, _ ruta: String, cuerpo: Data?, token: String?) async throws -> Data {
        var peticion = URLRequest(url: base.appendingPathComponent(ruta))
        peticion.httpMethod = metodo
        peticion.setValue("application/json", forHTTPHeaderField: "Accept")
        if let cuerpo {
            peticion.httpBody = cuerpo
            peticion.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let token { peticion.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let datos: Data, respuesta: URLResponse
        do {
            (datos, respuesta) = try await sesion.data(for: peticion)
        } catch {
            throw ErrorDePlataforma.red
        }
        guard let http = respuesta as? HTTPURLResponse else { throw ErrorDePlataforma.red }
        switch http.statusCode {
        case 200..<300: return datos
        case 401: throw ErrorDePlataforma.noAutorizado
        case 409:
            struct Fallo: Decodable { let codigo: String }
            throw ErrorDePlataforma.conflicto(codigo: (try? JSONDecoder().decode(Fallo.self, from: datos))?.codigo ?? "conflicto")
        case 413: throw ErrorDePlataforma.demasiadoGrande
        case 422:
            struct Fallo: Decodable { let codigo: String }
            let codigo = (try? JSONDecoder().decode(Fallo.self, from: datos))?.codigo ?? "datos_invalidos"
            throw ErrorDePlataforma.rechazado(codigo: codigo)
        case 429:
            throw ErrorDePlataforma.limite(reintentarEn: http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init))
        default: throw ErrorDePlataforma.servidor(estado: http.statusCode)
        }
    }
}
