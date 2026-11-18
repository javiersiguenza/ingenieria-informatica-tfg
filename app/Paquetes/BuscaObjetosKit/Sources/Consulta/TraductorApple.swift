// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Español → inglés para los objetos que no están en el diccionario (AD-11; D06). Usa el framework
// Translation de Apple, que traduce en el dispositivo una vez descargados los idiomas: el texto no
// sale del teléfono. La sesión directa (`TranslationSession(installedSource:target:)`) existe desde
// iOS 26; en iOS 18–25 solo hay la vía de SwiftUI (`translationTask`), que aquí no se usa para no
// atar el módulo a la interfaz: en esas versiones el objeto fuera del diccionario no se puede buscar
// por voz y se avisa (el iPhone de las pruebas tiene iOS 27).
//
// La ruta lenta (D14) lo usa también al revés, inglés → español, para decir en voz alta la
// descripción del modelo de visión y lenguaje, que solo habla inglés.
//
// Si los idiomas no están descargados, la descarga la pide la interfaz con `translationTask` y
// `prepareTranslation()` (hoja del sistema, una sola vez y con conexión).

import Foundation
import Translation

public final class TraductorApple: Traductor, @unchecked Sendable {
    public enum Error: Swift.Error, Equatable, LocalizedError {
        case idiomaNoDescargado
        case noDisponible
        case vacio

        public var errorDescription: String? {
            switch self {
            case .idiomaNoDescargado:
                return "Para buscar objetos que no conozco hace falta descargar una vez la traducción de español a inglés."
            case .noDisponible: return "La traducción en el dispositivo no está disponible en esta versión de iOS."
            case .vacio: return "No he podido traducir el objeto."
            }
        }
    }

    public static let origen = Locale.Language(identifier: "es")
    public static let destino = Locale.Language(identifier: "en")

    private let desde: Locale.Language
    private let hacia: Locale.Language

    /// Por defecto, español → inglés (objetos fuera del diccionario).
    public init(desde: Locale.Language = TraductorApple.origen, hacia: Locale.Language = TraductorApple.destino) {
        self.desde = desde
        self.hacia = hacia
    }

    /// Inglés → español, para las descripciones de la ruta lenta.
    public static var alEspanol: TraductorApple { TraductorApple(desde: destino, hacia: origen) }

    /// ¿Están descargados los dos idiomas?
    public static func idiomasInstalados() async -> Bool {
        await LanguageAvailability().status(from: origen, to: destino) == .installed
    }

    /// Nombre de objeto en inglés, limpio para el codificador ("The red diary." → "red diary").
    public func traducir(_ objeto: String) async throws -> String {
        let limpio = Self.limpiar(try await traducirFrase(objeto))
        guard !limpio.isEmpty else { throw Error.vacio }
        return limpio
    }

    /// Traducción tal cual, sin limpiar (frases completas).
    public func traducirFrase(_ texto: String) async throws -> String {
        guard #available(iOS 26.0, *) else { throw Error.noDisponible }
        switch await LanguageAvailability().status(from: desde, to: hacia) {
        case .installed: break
        case .supported: throw Error.idiomaNoDescargado
        default: throw Error.noDisponible
        }
        let sesion = TranslationSession(installedSource: desde, target: hacia)
        let respuesta = try await sesion.translate(texto)
        let resultado = respuesta.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resultado.isEmpty else { throw Error.vacio }
        return resultado
    }

    /// Minúsculas, sin puntuación ni artículo inicial: "The red diary." → "red diary". El codificador
    /// se calculó con nombres sueltos ("mug"), igual que el diccionario.
    public static func limpiar(_ texto: String) -> String {
        var palabras = texto.lowercased()
            .components(separatedBy: CharacterSet.letters.union(.decimalDigits).union(CharacterSet(charactersIn: "-'")).inverted)
            .filter { !$0.isEmpty }
        while let primera = palabras.first, ["the", "a", "an", "my", "your", "some"].contains(primera), palabras.count > 1 {
            palabras.removeFirst()
        }
        return palabras.joined(separator: " ")
    }
}
