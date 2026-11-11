// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
@testable import Consulta

@Suite("Tokenizador CLIP")
struct TokenizadorCLIPTests {
    struct Caso: Decodable {
        let texto: String
        let tokens: [Int32]
    }

    static let tokenizador = try! TokenizadorCLIP()

    static func casos() throws -> [Caso] {
        let url = try #require(Bundle.module.url(forResource: "tokens_clip", withExtension: "json"))
        return try JSONDecoder().decode([Caso].self, from: Data(contentsOf: url))
    }

    /// Los 222 casos de modelos/generar_tokenizador.py: frases del diccionario, objetos fuera de él,
    /// atributos y casos difíciles (comillas tipográficas, ligaduras, ancho completo, HTML, emojis,
    /// textos de más de 77 tokens). Igualdad exacta con clip.tokenize.
    @Test func coincideConLaReferenciaDePython() throws {
        let casos = try Self.casos()
        #expect(casos.count >= 200)
        var fallos: [String] = []
        for caso in casos where Self.tokenizador.tokens(caso.texto) != caso.tokens {
            fallos.append("\(caso.texto.prefix(40)): \(Self.tokenizador.tokens(caso.texto)) ≠ \(caso.tokens)")
        }
        #expect(fallos.isEmpty, "\(fallos.count) casos distintos:\n\(fallos.prefix(10).joined(separator: "\n"))")
    }

    @Test func especialesYRelleno() {
        let t = Self.tokenizador
        #expect(t.tokenInicio == 49406)
        #expect(t.tokenFin == 49407)
        #expect(t.tokens("") == [49406, 49407])
        let fila = t.filaDeEntrada("mug")
        #expect(fila.count == 77)
        #expect(fila.prefix(3) == [49406, t.codificar("mug")[0], 49407])
        #expect(fila.dropFirst(3).allSatisfy { $0 == 0 })
    }

    @Test func recortaA77ConElTokenDeFin() {
        let t = Self.tokenizador.tokens(String(repeating: "word ", count: 200))
        #expect(t.count == 77)
        #expect(t.last == 49407)
    }

    @Test func limpiezaComoFtfy() {
        #expect(TokenizadorCLIP.limpiar("  Rubik’s   CUBE\n") == "rubik's cube")
        #expect(TokenizadorCLIP.limpiar("ﬁsh") == "fish")
        #expect(TokenizadorCLIP.limpiar("Ｍｕｇ") == "mug")
        #expect(TokenizadorCLIP.limpiar("salt &amp;amp; pepper") == "salt & pepper")
        #expect(TokenizadorCLIP.limpiar("½ cup") == "½ cup")
    }

    @Test func rechazaUnaTablaIncompleta() {
        #expect(throws: TokenizadorCLIP.Error.fusionesIncorrectas(lineas: 1)) {
            try TokenizadorCLIP(fusiones: "a b\n")
        }
    }
}

@Suite("Codificador con diccionario")
struct CodificadorConDiccionarioTests {
    /// Doble del modelo Core ML: devuelve un vector fijo y cuenta las llamadas.
    final class ModeloFalso: ModeloDeTexto, @unchecked Sendable {
        var textos: [String] = []
        func vector(para texto: String) throws -> [Float] {
            textos.append(texto)
            return VectorDeTexto.normalizado([3, 4] + Array(repeating: 0, count: 510))
        }
    }

    func diccionario() throws -> DiccionarioDeConsultas {
        let v = Array(repeating: "0.01", count: 512).joined(separator: ",")
        return try DiccionarioDeConsultas(json: Data("""
        [{"id": "taza", "es": ["taza"], "en": "mug", "vector": [\(v)], "umbral": 0.3, "tamano": [0.06, 0.2]}]
        """.utf8))
    }

    @Test func usaElDiccionarioSiElObjetoEsta() async throws {
        let modelo = ModeloFalso()
        let c = try await CodificadorConDiccionario(diccionario: diccionario(), respaldo: modelo)
            .consulta(para: " MUG ", nombre: "taza")
        #expect(c.umbral == 0.3)
        #expect(c.rangoTamano == 0.06...0.2)
        #expect(modelo.textos.isEmpty)
    }

    @Test func usaElRespaldoParaObjetosNuevos() async throws {
        let modelo = ModeloFalso()
        let c = try await CodificadorConDiccionario(diccionario: diccionario(), respaldo: modelo)
            .consulta(para: "stapler", nombre: "grapadora")
        #expect(modelo.textos == ["stapler"])
        #expect(c.nombre == "grapadora")
        #expect(c.textoIngles == "stapler")
        #expect(c.umbral == CodificadorConDiccionario.umbralPorDefecto)
        #expect(c.rangoTamano == nil)
        #expect(abs(c.vector[0] - 0.6) < 1e-6 && abs(c.vector[1] - 0.8) < 1e-6)
    }

    @Test func erroresSinRespaldoOTextoVacio() async throws {
        let c = try CodificadorConDiccionario(diccionario: diccionario(), respaldo: nil)
        await #expect(throws: CodificadorConDiccionario.Error.sinRespaldo("stapler")) {
            try await c.consulta(para: "stapler", nombre: "grapadora")
        }
        await #expect(throws: CodificadorConDiccionario.Error.textoVacio) {
            try await c.consulta(para: "  ", nombre: "")
        }
    }

    @Test func cosenoYNormalizacion() {
        #expect(VectorDeTexto.normalizado([3, 4]) == [0.6, 0.8])
        #expect(VectorDeTexto.normalizado([0, 0]) == [0, 0])
        #expect(abs(VectorDeTexto.coseno([1, 0], [1, 1]) - 0.70710677) < 1e-6)
        #expect(VectorDeTexto.coseno([1], [1, 2]) == 0)
    }
}
