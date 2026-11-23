// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Rutas de la cuenta opcional (RF-14, RF-19; S02 y S03, servidor/README.md): alta, inicio y cierre
// de sesión, refresco, borrado, preferencias y vocabulario personal. Solo usan el token de acceso; nunca el de dispositivo
// de las métricas (AD-16), así que ninguna petición relaciona la cuenta con las métricas.

import Foundation
import Nucleo

/// Tokens que devuelven el alta, el inicio de sesión y el refresco.
public struct TokensDeCuenta: Codable, Equatable, Sendable {
    public var tokenAcceso: String
    /// Segundos de validez del token de acceso (900 en el servidor).
    public var caducaEn: Int
    public var tokenRefresco: String

    public init(tokenAcceso: String, caducaEn: Int, tokenRefresco: String) {
        self.tokenAcceso = tokenAcceso
        self.caducaEn = caducaEn
        self.tokenRefresco = tokenRefresco
    }

    enum CodingKeys: String, CodingKey {
        case tokenAcceso = "token_acceso", caducaEn = "caduca_en", tokenRefresco = "token_refresco"
    }
}

/// Preferencias que sincroniza la cuenta (RF-19). Mismos rangos que la tabla `preferencias`.
public struct PreferenciasDeUsuario: Codable, Equatable, Sendable {
    /// 0 (lenta) a 1 (rápida).
    public var velocidadVoz: Double
    /// 0 a 1 (la app nunca apaga del todo la vibración).
    public var intensidadHaptica: Double
    /// Tono espacial de guiado (RF-17).
    public var guiaSonora: Bool

    /// Valores de una instalación nueva: los mismos que los de fábrica del servidor.
    public static let deFabrica = PreferenciasDeUsuario(velocidadVoz: 0.5, intensidadHaptica: 1, guiaSonora: true)

    public init(velocidadVoz: Double, intensidadHaptica: Double, guiaSonora: Bool) {
        self.velocidadVoz = velocidadVoz
        self.intensidadHaptica = intensidadHaptica
        self.guiaSonora = guiaSonora
    }

    enum CodingKeys: String, CodingKey {
        case velocidadVoz = "velocidad_voz", intensidadHaptica = "intensidad_haptica", guiaSonora = "guia_sonora"
    }
}

/// Lo que devuelve el servidor: si la cuenta nunca guardó nada, `guardadas` es false y los valores
/// son los de fábrica.
public struct PreferenciasRemotas: Equatable, Sendable {
    public var preferencias: PreferenciasDeUsuario
    public var guardadas: Bool

    public init(preferencias: PreferenciasDeUsuario, guardadas: Bool) {
        self.preferencias = preferencias
        self.guardadas = guardadas
    }
}

public protocol ServicioDeCuenta: Sendable {
    func crearCuenta(email: String, contrasena: String) async throws -> TokensDeCuenta
    func iniciarSesion(email: String, contrasena: String) async throws -> TokensDeCuenta
    func refrescar(_ tokenRefresco: String) async throws -> TokensDeCuenta
    func cerrarSesion(acceso: String) async throws
    func borrarCuenta(acceso: String) async throws
    func leerPreferencias(acceso: String) async throws -> PreferenciasRemotas
    func guardarPreferencias(_ preferencias: PreferenciasDeUsuario, acceso: String) async throws
    func leerVocabulario(acceso: String) async throws -> [ObjetoPersonal]
    /// Crea o sustituye el objeto con ese identificador.
    func guardarObjeto(_ objeto: ObjetoPersonal, acceso: String) async throws
    /// Idempotente: no falla si el objeto ya no existía.
    func borrarObjeto(_ id: UUID, acceso: String) async throws
}

extension ClientePlataforma: ServicioDeCuenta {
    private struct Credenciales: Encodable { let email: String; let contrasena: String }

    public func crearCuenta(email: String, contrasena: String) async throws -> TokensDeCuenta {
        try await tokens("POST", "v1/cuentas", cuerpo: JSONEncoder().encode(Credenciales(email: email, contrasena: contrasena)))
    }

    public func iniciarSesion(email: String, contrasena: String) async throws -> TokensDeCuenta {
        try await tokens("POST", "v1/sesiones", cuerpo: JSONEncoder().encode(Credenciales(email: email, contrasena: contrasena)))
    }

    public func refrescar(_ tokenRefresco: String) async throws -> TokensDeCuenta {
        struct Cuerpo: Encodable { let token_refresco: String }
        return try await tokens("POST", "v1/sesiones/refresco", cuerpo: JSONEncoder().encode(Cuerpo(token_refresco: tokenRefresco)))
    }

    public func cerrarSesion(acceso: String) async throws {
        _ = try await pedir("DELETE", "v1/sesiones/actual", cuerpo: nil, token: acceso)
    }

    public func borrarCuenta(acceso: String) async throws {
        _ = try await pedir("DELETE", "v1/cuentas/yo", cuerpo: nil, token: acceso)
    }

    public func leerPreferencias(acceso: String) async throws -> PreferenciasRemotas {
        struct Respuesta: Decodable {
            let velocidad_voz: Double, intensidad_haptica: Double, guia_sonora: Bool
            let actualizada: String?
        }
        let datos = try await pedir("GET", "v1/cuentas/yo/preferencias", cuerpo: nil, token: acceso)
        guard let r = try? JSONDecoder().decode(Respuesta.self, from: datos) else { throw ErrorDePlataforma.red }
        return PreferenciasRemotas(preferencias: PreferenciasDeUsuario(velocidadVoz: r.velocidad_voz,
                                                                       intensidadHaptica: r.intensidad_haptica,
                                                                       guiaSonora: r.guia_sonora),
                                   guardadas: r.actualizada != nil)
    }

    public func guardarPreferencias(_ preferencias: PreferenciasDeUsuario, acceso: String) async throws {
        _ = try await pedir("PUT", "v1/cuentas/yo/preferencias", cuerpo: JSONEncoder().encode(preferencias), token: acceso)
    }

    public func leerVocabulario(acceso: String) async throws -> [ObjetoPersonal] {
        struct Objeto: Decodable { let id: UUID; let alias: String; let descripcion_en: String }
        let datos = try await pedir("GET", "v1/cuentas/yo/vocabulario", cuerpo: nil, token: acceso)
        // Una respuesta ilegible no puede confundirse con un vocabulario vacío (borraría el del teléfono).
        guard let lista = try? JSONDecoder().decode([Objeto].self, from: datos) else { throw ErrorDePlataforma.red }
        return lista.map { ObjetoPersonal(id: $0.id, alias: $0.alias, descripcionEn: $0.descripcion_en) }
    }

    public func guardarObjeto(_ objeto: ObjetoPersonal, acceso: String) async throws {
        struct Cuerpo: Encodable { let alias: String; let descripcion_en: String }
        let cuerpo = try JSONEncoder().encode(Cuerpo(alias: objeto.alias, descripcion_en: objeto.descripcionEn))
        _ = try await pedir("PUT", "v1/cuentas/yo/vocabulario/\(objeto.id.uuidString.lowercased())", cuerpo: cuerpo, token: acceso)
    }

    public func borrarObjeto(_ id: UUID, acceso: String) async throws {
        _ = try await pedir("DELETE", "v1/cuentas/yo/vocabulario/\(id.uuidString.lowercased())", cuerpo: nil, token: acceso)
    }

    private func tokens(_ metodo: String, _ ruta: String, cuerpo: Data) async throws -> TokensDeCuenta {
        let datos = try await pedir(metodo, ruta, cuerpo: cuerpo, token: nil)
        guard let tokens = try? JSONDecoder().decode(TokensDeCuenta.self, from: datos) else { throw ErrorDePlataforma.red }
        return tokens
    }
}

/// Comprobaciones previas al envío, para avisar en el acto (el servidor vuelve a comprobarlo todo).
public enum ValidacionDeCuenta {
    public static let longitudMinima = 8
    public static let longitudMaxima = 128

    /// Texto del error, o nil si el email parece válido.
    public static func errorDeEmail(_ email: String) -> String? {
        let e = email.trimmingCharacters(in: .whitespaces)
        if e.isEmpty { return "Escribe tu correo electrónico." }
        let partes = e.split(separator: "@", omittingEmptySubsequences: false)
        guard partes.count == 2, !partes[0].isEmpty, partes[1].contains("."), !partes[1].hasPrefix("."),
              !partes[1].hasSuffix("."), !e.contains(" ") else {
            return "El correo electrónico no es válido. Debe tener la forma nombre@dominio.es."
        }
        return nil
    }

    /// Texto del error, o nil si la contraseña se admite (OWASP ASVS: longitud, sin reglas de composición).
    public static func errorDeContrasena(_ contrasena: String, email: String) -> String? {
        if contrasena.count < longitudMinima { return "La contraseña debe tener al menos \(longitudMinima) caracteres." }
        if contrasena.count > longitudMaxima { return "La contraseña no puede pasar de \(longitudMaxima) caracteres." }
        if contrasena.lowercased() == email.trimmingCharacters(in: .whitespaces).lowercased() {
            return "La contraseña no puede ser igual que el correo."
        }
        return nil
    }

    /// Mensaje para el usuario de un error de la plataforma al entrar o crear la cuenta.
    public static func mensaje(_ error: Error, alCrear: Bool) -> String {
        switch error as? ErrorDePlataforma {
        case .noAutorizado: return alCrear ? "No se ha podido crear la cuenta." : "Correo o contraseña incorrectos."
        case .conflicto(let codigo) where codigo == "email_en_uso":
            return "Ya existe una cuenta con ese correo. Inicia sesión con ella."
        case .rechazado: return "El servidor no admite esos datos. Revisa el correo y la contraseña."
        case .limite: return "Demasiados intentos. Espera unos minutos y vuelve a probar."
        case .red: return "No hay conexión con el servidor. La app sigue funcionando sin cuenta."
        case .servidor, .conflicto, .demasiadoGrande: return "El servidor no responde bien. Prueba más tarde."
        case nil: return "Ha ocurrido un error inesperado."
        }
    }
}
