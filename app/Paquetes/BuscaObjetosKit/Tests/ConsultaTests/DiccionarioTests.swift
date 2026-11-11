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

    /// Formato v2 (D03): id, categoría y varias entradas.
    func jsonV2() -> Data {
        let v = Array(repeating: "0.01", count: 512).joined(separator: ",")
        func entrada(_ id: String, _ categoria: String, _ es: String) -> String {
            #"{"id": "\#(id)", "categoria": "\#(categoria)", "es": [\#(es)], "en": "\#(id)", "vector": [\#(v)], "umbral": 0.25, "tamano": [0.05, 0.3]}"#
        }
        return Data(("[" + [
            entrada("taza", "Cocina", #""taza", "tazas""#),
            entrada("raton", "Electrónica", #""ratón", "ratones""#),
            entrada("cuchara", "Cocina", #""cuchara""#),
            entrada("abrebotellas", "Cocina", #""abrebotellas""#),
        ].joined(separator: ",") + "]").utf8)
    }

    @Test func leeElFormatoV2YBuscaPlurales() throws {
        let d = try DiccionarioDeConsultas(json: jsonV2())
        #expect(d.entrada(para: "Ratones")?.id == "raton")
        #expect(d.entrada(para: "tazas")?.categoria == "Cocina")
        #expect(d.consulta(para: "tazas")?.nombre == "tazas")
    }

    @Test func agrupaPorCategoriaEnOrdenAlfabetico() throws {
        let grupos = try DiccionarioDeConsultas(json: jsonV2()).grupos
        #expect(grupos.map(\.categoria) == ["Cocina", "Electrónica"])
        #expect(grupos[0].nombres == ["abrebotellas", "cuchara", "taza"])
        #expect(grupos[1].nombres == ["ratón"])
    }

    @Test func sinCategoriaVaAOtros() throws {
        #expect(try DiccionarioDeConsultas(json: json()).grupos == [GrupoDeObjetos(categoria: "Otros", nombres: ["gafas"])])
    }

    @Test func rechazaUnNombreEnDosObjetos() {
        let v = Array(repeating: "0.01", count: 512).joined(separator: ",")
        let datos = Data(#"[{"es": ["cazo"], "en": "saucepan", "vector": [\#(v)], "umbral": 0.2}, {"es": ["Cazo"], "en": "ladle", "vector": [\#(v)], "umbral": 0.2}]"#.utf8)
        #expect(throws: DiccionarioDeConsultas.Error.nombreRepetido("Cazo")) {
            try DiccionarioDeConsultas(json: datos)
        }
    }

    @Test func rechazaRangosInvertidos() {
        #expect(throws: DiccionarioDeConsultas.Error.rangoIncorrecto(objeto: "glasses")) {
            try DiccionarioDeConsultas(json: json(tamano: "[0.3, 0.1]"))
        }
    }
}
