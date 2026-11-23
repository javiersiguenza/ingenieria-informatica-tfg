// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Pruebas del vocabulario personal en la voz y en la consulta (D13).

import Foundation
import Nucleo
import Testing
@testable import Consulta

private struct TraductorFijo: Traductor {
    var resultado = "reading stand"
    func traducir(_ objeto: String) async throws -> String { resultado }
}

private struct ModeloFijo: ModeloDeTexto {
    func vector(para texto: String) throws -> [Float] { [Float](repeating: 0.5, count: 512) }
}

@Suite("Objetos personales")
struct ObjetoPersonalTests {
    static let base: ExtractorDeObjetoES = {
        let url = Bundle.module.url(forResource: "vocabulario_es", withExtension: "json")!
        return ExtractorDeObjetoES(vocabulario: try! JSONDecoder().decode([EntradaVocabulario].self, from: Data(contentsOf: url)))
    }()

    static func con(_ alias: String...) -> ExtractorDeObjetoES {
        var e = base
        e.personales = alias.map { ObjetoPersonal(alias: $0, descripcionEn: "x") }
        return e
    }

    func personal(_ i: IntencionDeVoz) -> String? {
        if case .buscarPersonal(let o, _) = i { return o.alias }
        return nil
    }

    @Test(arguments: ["¿Dónde están mis gafas de leer?", "busca las GAFAS DE LEER por favor", "gafas de leer"])
    func reconoceElAlias(_ frase: String) {
        #expect(personal(Self.con("mis gafas de leer").interpretar(frase)) == "mis gafas de leer")
    }

    @Test func elAliasMasLargoGana() {
        #expect(personal(Self.con("gafas", "gafas de leer").interpretar("dónde están mis gafas de leer")) == "gafas de leer")
    }

    @Test func noTapaElDiccionario() {
        let e = Self.con("mis gafas", "coche")
        #expect(personal(e.interpretar("busca mis gafas")) == "mis gafas")
        #expect(personal(e.interpretar("busca las gafas de sol")) == nil)      // nombre más largo del diccionario
        #expect(personal(e.interpretar("busca las gafas rojas")) == nil)       // describe otras
        #expect(personal(e.interpretar("dónde están las llaves del coche")) == nil)
        #expect(personal(Self.base.interpretar("busca mis gafas")) == nil)
    }

    @Test func avisaDeLosDetallesQueNoUsa() {
        guard case .buscarPersonal(_, let sinUsar) = Self.con("gafas de leer").interpretar("busca las gafas de leer negras") else {
            Issue.record("no reconoce el alias"); return
        }
        #expect(sinUsar == ["negras"])
    }

    @Test func lasOrdenesSiguenSiendoOrdenes() {
        let e = Self.con("si", "esto")
        #expect(e.interpretar("sí") == .confirmar)
        #expect(e.interpretar("no es esto") == .rechazar)
        #expect(e.interpretar("cancela") == .cancelar)
    }

    @Test(arguments: [("Guárdalo como mis gafas de leer", "mis gafas de leer"), ("oye, guarda esto como llaves del coche por favor", "llaves del coche"),
                      ("llámala la taza de Ana", "la taza de ana")])
    func guardarPorVoz(_ caso: (String, String)) {
        #expect(Self.base.interpretar(caso.0) == .guardarComo(caso.1))
    }

    @Test(arguments: ["guárdalo", "guárdalo como", "busca el guarda llaves", "cómo guardo las llaves"])
    func noEsGuardar(_ frase: String) {
        if case .guardarComo = Self.base.interpretar(frase) { Issue.record("«\(frase)»") }
    }

    @Test func nombresQueNoSirven() {
        for malo in ["", "  ", "sí", "cancela", "no es esto", "qué hay delante", "guárdalo como taza", String(repeating: "a", count: 81)] {
            #expect(Self.base.errorDeAlias(malo) != nil, "«\(malo)»")
        }
        for bueno in ["mis gafas de leer", "Pepito", "taza"] { #expect(Self.base.errorDeAlias(bueno) == nil, "«\(bueno)»") }
    }

    @Test func descripcionConYSinDiccionario() async throws {
        let conocida = try await PreparadorDeObjetoPersonal.traducir("mi taza roja", extractor: Self.base, traductor: TraductorFijo())
        #expect(conocida == .init(ingles: "red mug", sinTraducir: []))
        let nueva = try await PreparadorDeObjetoPersonal.traducir("atril", extractor: Self.base, traductor: TraductorFijo())
        #expect(nueva.ingles == "reading stand")
        // El alias de otro objeto no sirve de descripción.
        let conAlias = try await PreparadorDeObjetoPersonal.traducir("taza", extractor: Self.con("taza"), traductor: TraductorFijo())
        #expect(conAlias.ingles == "mug")
        await #expect(throws: PreparadorDeObjetoPersonal.Error.noEntendida) {
            try await PreparadorDeObjetoPersonal.traducir("cancela", extractor: Self.base, traductor: TraductorFijo())
        }
        await #expect(throws: PreparadorDeObjetoPersonal.Error.demasiadoLarga) {
            try await PreparadorDeObjetoPersonal.traducir("atril", extractor: Self.base, traductor: TraductorFijo(resultado: String(repeating: "a", count: 121)))
        }
    }

    @Test func conservaUmbralYTamanoDelObjetoBaseYNuncaEsDelDiccionario() async throws {
        let vector = [Float](repeating: 0.1, count: 512)
        let entradas = [EntradaDiccionario(id: "gafas", categoria: nil, es: ["gafas"], en: "glasses", vector: vector, umbral: 0.12, tamano: [0.08, 0.2]),
                        EntradaDiccionario(id: "caja", categoria: nil, es: ["caja"], en: "box", vector: vector, umbral: 0.6, tamano: [0.1, 1])]
        let diccionario = try DiccionarioDeConsultas(json: JSONEncoder().encode(entradas))
        let codificador = CodificadorConDiccionario(diccionario: diccionario, respaldo: ModeloFijo())
        func consulta(_ ingles: String) async throws -> ConsultaDeObjeto {
            try await PreparadorDeObjetoPersonal.consulta(para: ObjetoPersonal(alias: "lo mío", descripcionEn: ingles), codificador: codificador)
        }
        let negras = try await consulta("small black glasses")
        #expect(negras.umbral == 0.12 && negras.rangoTamano == 0.08...0.2 && negras.nombre == "lo mío")
        let joyero = try await consulta("jewelry box")
        #expect(joyero.umbral == CodificadorConDiccionario.umbralPorDefecto && joyero.rangoTamano == nil)
        for ingles in ["glasses", "small black glasses", "jewelry box"] {
            let c = try await consulta(ingles)
            #expect(c.origen == .personal && c.conAtributos)
        }
    }

    @Test func elPlanEsperaAlCodificador() {
        let o = ObjetoPersonal(alias: "mis gafas", descripcionEn: "black glasses")
        #expect(PlanificadorDeVoz.accion(para: .buscarPersonal(o, sinUsar: []), codificadorListo: true).0 == .buscarPersonal(o))
        #expect(PlanificadorDeVoz.accion(para: .buscarPersonal(o, sinUsar: []), codificadorListo: false).0.aviso != nil)
        #expect(PlanificadorDeVoz.accion(para: .buscarPersonal(o, sinUsar: ["rojas"]), codificadorListo: true).aclaracion?.contains("rojas") == true)
    }
}
