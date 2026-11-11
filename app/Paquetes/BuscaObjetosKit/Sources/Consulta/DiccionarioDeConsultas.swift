// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Diccionario de objetos con su traducción, sinónimos, vector precalculado, umbral y tamaño. El
// fichero lo genera D03 (≥ 100 objetos) y el umbral, D04; aquí solo se define el formato y la carga.

import Foundation
import Nucleo

public struct EntradaDiccionario: Codable, Equatable, Sendable {
    /// Nombre en español y sinónimos ("gafas", "lentes").
    public var es: [String]
    /// Texto en inglés con el que se calculó el vector.
    public var en: String
    public var vector: [Float]
    public var umbral: Float
    /// [mínimo, máximo] del lado mayor del objeto, en metros.
    public var tamano: [Float]?
}

public struct DiccionarioDeConsultas: Sendable {
    public enum Error: Swift.Error, Equatable {
        case dimensionIncorrecta(objeto: String, esperada: Int, encontrada: Int)
        case rangoIncorrecto(objeto: String)
    }

    public static let dimensionVector = 512

    public let entradas: [EntradaDiccionario]
    private let porNombre: [String: EntradaDiccionario]

    public init(json: Data) throws {
        let entradas = try JSONDecoder().decode([EntradaDiccionario].self, from: json)
        for entrada in entradas {
            guard entrada.vector.count == Self.dimensionVector else {
                throw Error.dimensionIncorrecta(objeto: entrada.en, esperada: Self.dimensionVector,
                                                encontrada: entrada.vector.count)
            }
            if let t = entrada.tamano, t.count != 2 || t[0] > t[1] {
                throw Error.rangoIncorrecto(objeto: entrada.en)
            }
        }
        self.entradas = entradas
        var indice: [String: EntradaDiccionario] = [:]
        for entrada in entradas {
            for nombre in entrada.es { indice[Self.normalizar(nombre)] = entrada }
        }
        porNombre = indice
    }

    /// Busca por nombre en español sin distinguir mayúsculas ni tildes.
    public func entrada(para nombre: String) -> EntradaDiccionario? {
        porNombre[Self.normalizar(nombre)]
    }

    public func consulta(para nombre: String) -> ConsultaDeObjeto? {
        guard let e = entrada(para: nombre) else { return nil }
        let rango = e.tamano.map { $0[0]...$0[1] }
        return ConsultaDeObjeto(nombre: nombre, textoIngles: e.en, vector: e.vector, umbral: e.umbral,
                                rangoTamano: rango)
    }

    static func normalizar(_ texto: String) -> String {
        texto.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es_ES"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
