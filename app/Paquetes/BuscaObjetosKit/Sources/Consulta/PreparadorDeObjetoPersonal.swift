// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Del vocabulario personal a la consulta (RF-15, RF-19; D13).
//  - Al guardar: descripción en español → texto en inglés, con las mismas reglas que la voz (diccionario
//    y atributos) y, si el objeto no está en el diccionario, con la traducción en el dispositivo.
//  - Al buscar: texto en inglés → vector. Si el texto es «atributos conocidos + objeto del diccionario»
//    conserva el umbral y el tamaño de ese objeto, igual que una búsqueda hablada con atributos.

import Foundation
import Nucleo

public enum PreparadorDeObjetoPersonal {
    public struct Resultado: Equatable, Sendable {
        public var ingles: String
        /// Palabras que no se han podido traducir y no se usarán al buscar.
        public var sinTraducir: [String]
    }

    public enum Error: Swift.Error, Equatable, LocalizedError {
        case noEntendida
        case demasiadoLarga

        public var errorDescription: String? {
            switch self {
            case .noEntendida: return "No entiendo la descripción. Di qué objeto es y cómo es, por ejemplo: gafas negras de metal."
            case .demasiadoLarga: return "La descripción es demasiado larga. Usa menos palabras."
            }
        }
    }

    public static func traducir(_ descripcion: String, extractor: ExtractorDeObjetoES, traductor: Traductor) async throws -> Resultado {
        var extractor = extractor
        extractor.personales = []  // una descripción no puede apoyarse en otro alias
        guard case .buscar(let p) = extractor.interpretar(descripcion) else { throw Error.noEntendida }
        let resultado: Resultado
        if let ingles = p.textoIngles {
            resultado = Resultado(ingles: ingles, sinTraducir: p.sinTraducir)
        } else {
            resultado = Resultado(ingles: ObjetoPersonal.limpiar(try await traductor.traducir(p.frase)), sinTraducir: [])
        }
        guard !resultado.ingles.isEmpty else { throw Error.noEntendida }
        guard resultado.ingles.unicodeScalars.count <= ObjetoPersonal.longitudDescripcion else { throw Error.demasiadoLarga }
        return resultado
    }

    /// Objeto del diccionario al que se refiere un texto en inglés: «small black glasses» → «glasses».
    /// Solo si delante únicamente hay atributos conocidos («jewelry box» no es una «box» cualquiera).
    static func base(de ingles: String, en diccionario: DiccionarioDeConsultas) -> EntradaDiccionario? {
        let palabras = ingles.lowercased().split(separator: " ").map(String.init)
        for corte in palabras.indices {
            guard palabras[..<corte].allSatisfy(ExtractorDeObjetoES.palabrasDeAtributo.contains) else { return nil }
            if let e = diccionario.entrada(ingles: palabras[corte...].joined(separator: " ")) { return e }
        }
        return nil
    }

    public static func consulta(para objeto: ObjetoPersonal, codificador: CodificadorConDiccionario) async throws -> ConsultaDeObjeto {
        var consulta = try await codificador.consulta(para: objeto.descripcionEn, nombre: objeto.alias)
        if let diccionario = codificador.diccionario, let base = base(de: objeto.descripcionEn, en: diccionario) {
            consulta.umbral = base.umbral
            consulta.rangoTamano = base.tamano.map { $0[0]...$0[1] }
        }
        // Nunca «diccionario»: el origen decide qué guardan las métricas (RNF-12).
        consulta.origen = .personal
        consulta.conAtributos = true  // ya está descrito: tras un rechazo no se sugiere describirlo
        return consulta
    }
}
