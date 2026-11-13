// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Secretos de la app en el llavero de iOS (AD-15, RNF-09). En D12 guarda el token de dispositivo
// con el que se envían las métricas; D13 guardará aquí los tokens de la cuenta. Las entradas solo
// se leen en este dispositivo: no van a copias de seguridad ni al llavero de iCloud.

import Foundation
import Security

public protocol AlmacenDeSecretos: Sendable {
    func leer(_ clave: String) -> String?
    func guardar(_ valor: String, clave: String) throws
    func borrar(_ clave: String)
}

public enum ClaveDeSecreto {
    /// Token de dispositivo de las métricas (seudónimo, sin relación con la cuenta).
    public static let tokenDeDispositivo = "token_dispositivo"
}

public struct Llavero: AlmacenDeSecretos {
    public struct Error: Swift.Error, Equatable {
        public let estado: OSStatus
    }

    let servicio: String

    public init(servicio: String = "com.javiersiguenza.tfg.buscaobjetos") {
        self.servicio = servicio
    }

    private func base(_ clave: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: servicio,
         kSecAttrAccount as String: clave]
    }

    public func leer(_ clave: String) -> String? {
        var consulta = base(clave)
        consulta[kSecReturnData as String] = true
        consulta[kSecMatchLimit as String] = kSecMatchLimitOne
        var resultado: CFTypeRef?
        guard SecItemCopyMatching(consulta as CFDictionary, &resultado) == errSecSuccess,
              let datos = resultado as? Data else { return nil }
        return String(data: datos, encoding: .utf8)
    }

    public func guardar(_ valor: String, clave: String) throws {
        borrar(clave)
        var alta = base(clave)
        alta[kSecValueData as String] = Data(valor.utf8)
        // Disponible tras el primer desbloqueo (el envío puede ocurrir con la pantalla bloqueada)
        // y solo en este dispositivo.
        alta[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let estado = SecItemAdd(alta as CFDictionary, nil)
        guard estado == errSecSuccess else { throw Error(estado: estado) }
    }

    public func borrar(_ clave: String) {
        SecItemDelete(base(clave) as CFDictionary)
    }
}
