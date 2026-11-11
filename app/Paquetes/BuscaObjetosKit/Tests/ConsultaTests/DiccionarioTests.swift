// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
@testable import Consulta

@Suite("Diccionario de consultas")
struct DiccionarioTests {
    func json(vector n: Int = 512, tamano: String = "[0.10, 0.18]") -> Data {
        let v = Array(repeating: "0.01", count: n).joined(separator: ",")
        return Data("""
        [{"es": ["gafas", "lentes"], "en": "glasses", "vector": [\(v)], "umbral": 0.12, "tamano": \(tamano)}]
        """.utf8)
    }

    @Test func buscaSinTildesNiMayusculas() throws {
        let d = try DiccionarioDeConsultas(json: json())
        #expect(d.entrada(para: "Gafas")?.en == "glasses")
        #expect(d.entrada(para: " LENTES ")?.en == "glasses")
        #expect(d.entrada(para: "llaves") == nil)
    }

    @Test func construyeLaConsulta() throws {
        let c = try #require(try DiccionarioDeConsultas(json: json()).consulta(para: "lentes"))
        #expect(c.nombre == "lentes")
        #expect(c.textoIngles == "glasses")
        #expect(c.rangoTamano == 0.10...0.18)
        #expect(c.umbral == 0.12)
    }

    @Test func rechazaVectoresDeOtraDimension() {
        #expect(throws: DiccionarioDeConsultas.Error.dimensionIncorrecta(objeto: "glasses", esperada: 512, encontrada: 256)) {
            try DiccionarioDeConsultas(json: json(vector: 256))
        }
    }

    @Test func rechazaRangosInvertidos() {
        #expect(throws: DiccionarioDeConsultas.Error.rangoIncorrecto(objeto: "glasses")) {
            try DiccionarioDeConsultas(json: json(tamano: "[0.3, 0.1]"))
        }
    }
}
