// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Configuración remota de la app (A08): lo que se puede cambiar desde el panel de administración
// sin publicar otra versión. Se pide al abrir la app con `GET /v1/configuracion`, que es pública y
// no lleva ninguna credencial (ni el token de la instalación ni el de la cuenta). Se guarda en el
// teléfono y, sin red, se sigue con lo último recibido. Nada de esto impide buscar: un aviso de
// mantenimiento o una versión mínima solo se muestran y se dicen una vez al abrirse.

import Foundation
import Observation

public struct ConfiguracionRemota: Codable, Equatable, Sendable {
    /// Aviso que la app muestra y lee al abrirse (p. ej. una parada prevista del servidor).
    public var mantenimiento: String?
    /// Versión por debajo de la cual se recomienda actualizar («1.2» o «1.2.3»).
    public var versionMinima: String?
    /// Valor inicial de la comprobación con el modelo de visión, mientras no se cambie en Ajustes.
    public var comprobacionPorDefecto: Bool

    /// Lo que vale la app recién instalada y sin haber hablado nunca con el servidor.
    public static let deFabrica = ConfiguracionRemota(mantenimiento: nil, versionMinima: nil, comprobacionPorDefecto: true)

    public init(mantenimiento: String?, versionMinima: String?, comprobacionPorDefecto: Bool) {
        self.mantenimiento = mantenimiento
        self.versionMinima = versionMinima
        self.comprobacionPorDefecto = comprobacionPorDefecto
    }

    enum CodingKeys: String, CodingKey {
        case mantenimiento
        case versionMinima = "version_minima"
        case comprobacionPorDefecto = "comprobacion_por_defecto"
    }

    /// Aviso de mantenimiento sin espacios sobrantes; nil si no hay o está vacío.
    public var avisoDeMantenimiento: String? {
        guard let texto = mantenimiento?.trimmingCharacters(in: .whitespacesAndNewlines), !texto.isEmpty else { return nil }
        return texto
    }

    /// La versión instalada es anterior a la mínima recomendada. Con una versión mínima ilegible
    /// no se recomienda nada.
    public func recomiendaActualizar(versionApp: String) -> Bool {
        guard let minima = versionMinima, let a = Self.componentes(versionApp), let b = Self.componentes(minima) else { return false }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    /// «1.2.3» → [1, 2, 3]; nil si algún componente no es un número.
    static func componentes(_ version: String) -> [Int]? {
        let partes = version.trimmingCharacters(in: .whitespaces).split(separator: ".", omittingEmptySubsequences: false)
        guard !partes.isEmpty, partes.count <= 4 else { return nil }
        var numeros: [Int] = []
        for parte in partes {
            guard let n = Int(parte), n >= 0 else { return nil }
            numeros.append(n)
        }
        return numeros
    }

    /// Lo que se muestra en pantalla al abrirse, en orden: mantenimiento y actualización.
    public func avisos(versionApp: String) -> [String] {
        var lista: [String] = []
        if let aviso = avisoDeMantenimiento { lista.append(aviso) }
        if recomiendaActualizar(versionApp: versionApp) {
            lista.append("Hay una versión más reciente de Rastro. Conviene actualizarla.")
        }
        return lista
    }
}

extension ClientePlataforma {
    /// Configuración remota. No lleva ninguna credencial.
    public func configuracion() async throws -> ConfiguracionRemota {
        let datos = try await pedir("GET", "v1/configuracion", cuerpo: nil, token: nil)
        guard let configuracion = try? JSONDecoder().decode(ConfiguracionRemota.self, from: datos) else { throw ErrorDePlataforma.red }
        return configuracion
    }
}

@MainActor
@Observable
public final class GestorDeConfiguracion {
    static let clave = "configuracionRemota.ultima"

    /// La última recibida del servidor (o la de fábrica si nunca se recibió ninguna).
    public private(set) var actual: ConfiguracionRemota
    /// Se ha recibido alguna vez del servidor, en este arranque o en otro anterior.
    public private(set) var recibida: Bool

    @ObservationIgnored private let preferencias: UserDefaults
    @ObservationIgnored private let leer: (@Sendable () async throws -> ConfiguracionRemota)?
    @ObservationIgnored private let versionApp: String
    /// Lo ya dicho en voz alta en este arranque: cada aviso se lee una sola vez.
    @ObservationIgnored private var dichos: Set<String> = []

    public init(preferencias: UserDefaults = .standard, versionApp: String,
                leer: (@Sendable () async throws -> ConfiguracionRemota)?) {
        self.preferencias = preferencias
        self.versionApp = versionApp
        self.leer = leer
        if let datos = preferencias.data(forKey: Self.clave),
           let guardada = try? JSONDecoder().decode(ConfiguracionRemota.self, from: datos) {
            actual = guardada
            recibida = true
        } else {
            actual = .deFabrica
            recibida = false
        }
    }

    /// Con la plataforma de Info.plist (sin ella no se pide nada) y la versión del paquete.
    public static func deLaApp(bundle: Bundle = .main) -> GestorDeConfiguracion {
        let cliente = AjustesDeMetricas.urlDeLaPlataforma(bundle: bundle).flatMap { ClientePlataforma(base: $0) }
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        return GestorDeConfiguracion(versionApp: version, leer: cliente.map { c in { try await c.configuracion() } })
    }

    /// Avisos visibles ahora mismo.
    public var avisos: [String] { actual.avisos(versionApp: versionApp) }

    /// Pide la configuración al servidor. Si falla (sin red, servidor caído, límite de peticiones)
    /// se queda la última recibida.
    /// - Returns: true si se ha recibido.
    @discardableResult
    public func actualizar() async -> Bool {
        guard let leer, let nueva = try? await leer() else { return false }
        actual = nueva
        recibida = true
        if let datos = try? JSONEncoder().encode(nueva) { preferencias.set(datos, forKey: Self.clave) }
        return true
    }

    /// Los avisos que todavía no se han dicho en este arranque; al pedirlos se dan por dichos.
    public func avisosPorDecir() -> [String] {
        let nuevos = avisos.filter { !dichos.contains($0) }
        dichos.formUnion(nuevos)
        return nuevos
    }
}
