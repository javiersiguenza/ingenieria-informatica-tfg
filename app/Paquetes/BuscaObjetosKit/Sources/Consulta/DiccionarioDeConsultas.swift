// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Diccionario de objetos con su traducción, sinónimos, vector precalculado, umbral y tamaño. El
// fichero (consultas.json v2) lo genera modelos/diccionario/generar_diccionario.py (D03) a partir de
// objetos.csv; el umbral por objeto lo calibra D04. Aquí se define el formato, la carga y la búsqueda.

import Foundation
import Nucleo

public struct EntradaDiccionario: Codable, Equatable, Sendable {
    /// Identificador estable ("gafas_sol"); opcional para leer diccionarios de la v1.
    public var id: String?
    /// Agrupación para el selector ("Cocina"); opcional por la misma razón.
    public var categoria: String?
    /// Nombre en español, sinónimos y plurales ("gafas", "lentes"); el primero es el que se muestra.
    public var es: [String]
    /// Texto en inglés con el que se calculó el vector.
    public var en: String
    public var vector: [Float]
    public var umbral: Float
    /// [mínimo, máximo] del lado mayor del objeto, en metros.
    public var tamano: [Float]?
}

/// Objetos de una categoría, para el selector de la app.
public struct GrupoDeObjetos: Equatable, Sendable, Identifiable {
    public var categoria: String
    /// Primer nombre de cada entrada, en orden alfabético español.
    public var nombres: [String]
    public var id: String { categoria }
}

public struct DiccionarioDeConsultas: Sendable {
    public enum Error: Swift.Error, Equatable {
        case dimensionIncorrecta(objeto: String, esperada: Int, encontrada: Int)
        case rangoIncorrecto(objeto: String)
        case nombreRepetido(String)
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
            for nombre in entrada.es {
                let clave = Self.normalizar(nombre)
                // Un nombre en dos objetos haría la búsqueda ambigua (el generador ya lo comprueba).
                if let previa = indice[clave], previa != entrada { throw Error.nombreRepetido(nombre) }
                indice[clave] = entrada
            }
        }
        porNombre = indice
    }

    /// Objetos agrupados por categoría (en el orden en que aparecen en el fichero) y ordenados
    /// alfabéticamente dentro de cada una. Las entradas sin categoría van a «Otros».
    public var grupos: [GrupoDeObjetos] {
        var orden: [String] = []
        var nombres: [String: [String]] = [:]
        for entrada in entradas {
            guard let nombre = entrada.es.first else { continue }
            let categoria = entrada.categoria ?? "Otros"
            if nombres[categoria] == nil { orden.append(categoria) }
            nombres[categoria, default: []].append(nombre)
        }
        let espanol = Locale(identifier: "es_ES")
        return orden.map { categoria in
            GrupoDeObjetos(categoria: categoria, nombres: nombres[categoria, default: []].sorted {
                $0.compare($1, options: [.caseInsensitive, .diacriticInsensitive], locale: espanol) == .orderedAscending
            })
        }
    }

    /// Busca por nombre en español sin distinguir mayúsculas ni tildes.
    public func entrada(para nombre: String) -> EntradaDiccionario? {
        porNombre[Self.normalizar(nombre)]
    }

    /// Busca por el texto en inglés con el que se calculó el vector ("mug"), sin distinguir mayúsculas.
    /// La usa el codificador (D05) para no recalcular un vector que ya está en el diccionario.
    public func entrada(ingles texto: String) -> EntradaDiccionario? {
        let clave = Self.normalizar(texto)
        return entradas.first { Self.normalizar($0.en) == clave }
    }

    public func consulta(para nombre: String) -> ConsultaDeObjeto? {
        guard let e = entrada(para: nombre) else { return nil }
        let rango = e.tamano.map { $0[0]...$0[1] }
        return ConsultaDeObjeto(nombre: nombre, textoIngles: e.en, vector: e.vector, umbral: e.umbral,
                                rangoTamano: rango, origen: .diccionario)
    }

    static func normalizar(_ texto: String) -> String {
        texto.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es_ES"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
