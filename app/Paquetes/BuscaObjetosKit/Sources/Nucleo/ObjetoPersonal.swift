// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Objeto del vocabulario personal (RF-15, RF-19; D13): cómo lo llama el usuario y cómo se busca.
// Solo texto: ni fotos ni vectores (el vector se calcula en cada teléfono al buscar).

import Foundation

public struct ObjetoPersonal: Equatable, Hashable, Sendable, Identifiable {
    public static let longitudAlias = 80
    public static let longitudDescripcion = 120
    public static let maximo = 200

    /// Lo genera la app: se puede crear sin conexión y reenviar sin duplicar.
    public var id: UUID
    /// Como lo llama el usuario («mis gafas de leer»).
    public var alias: String
    /// Consulta en inglés con la que se busca ("black metal glasses").
    public var descripcionEn: String

    public init(id: UUID = UUID(), alias: String, descripcionEn: String) {
        self.id = id
        self.alias = alias
        self.descripcionEn = descripcionEn
    }

    /// Sin espacios en los extremos ni caracteres de control, como exige el servidor.
    public static func limpiar(_ texto: String) -> String {
        let control: Set<Unicode.GeneralCategory> = [.control, .format, .surrogate, .privateUse, .unassigned]
        var escalares = String.UnicodeScalarView()
        for e in texto.unicodeScalars { escalares.append(control.contains(e.properties.generalCategory) ? " " : e) }
        return String(escalares).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static let determinantes: Set<String> = [
        "el", "la", "los", "las", "un", "una", "unos", "unas", "mi", "mis", "tu", "tus", "su", "sus",
    ]

    /// Palabras del alias sin tildes, mayúsculas ni determinante inicial: con ellas se compara.
    public static func palabras(_ alias: String) -> [String] {
        let espanol = Locale(identifier: "es_ES")
        var p = alias.lowercased(with: espanol)
            .components(separatedBy: CharacterSet.letters.union(.decimalDigits).inverted)
            .filter { !$0.isEmpty }
            .map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: espanol) }
        while let primera = p.first, determinantes.contains(primera), p.count > 1 { p.removeFirst() }
        return p
    }

    /// Dos alias con la misma clave serían el mismo al decirlos en voz alta.
    public static func clave(_ alias: String) -> String { palabras(alias).joined(separator: " ") }
}
