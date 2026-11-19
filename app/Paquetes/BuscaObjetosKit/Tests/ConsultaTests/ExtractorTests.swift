// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Pruebas del extractor de voz (D07) con el vocabulario real del diccionario (145 objetos, 481
// nombres) y el banco de 50 frases de RF-01 (criterio: ≥ 90 % bien extraídas y traducidas).

import Foundation
import Testing
@testable import Consulta

@Suite("Extractor de objeto en español")
struct ExtractorTests {
    static let extractor: ExtractorDeObjetoES = {
        let url = Bundle.module.url(forResource: "vocabulario_es", withExtension: "json")!
        let vocabulario = try! JSONDecoder().decode([EntradaVocabulario].self, from: Data(contentsOf: url))
        return ExtractorDeObjetoES(vocabulario: vocabulario)
    }()

    struct FraseDelBanco: Decodable {
        var texto: String
        var intencion: String
        var id: String?
        var ingles: String?
        var frase: String?
    }

    struct Banco: Decodable { var frases: [FraseDelBanco] }

    static func acierta(_ f: FraseDelBanco, _ r: IntencionDeVoz) -> Bool {
        switch (f.intencion, r) {
        case ("cancelar", .cancelar), ("no_entendida", .noEntendida): return true
        case ("buscar", .buscar(let p)):
            if let id = f.id { return p.idDiccionario == id && p.textoIngles == f.ingles }
            return p.idDiccionario == nil && p.frase == f.frase
        default: return false
        }
    }

    @Test func bancoDeFrasesDeRF01() throws {
        let url = try #require(Bundle.module.url(forResource: "banco_frases_voz", withExtension: "json"))
        let banco = try JSONDecoder().decode(Banco.self, from: Data(contentsOf: url))
        #expect(banco.frases.count == 50)
        var fallos: [String] = []
        for f in banco.frases {
            let r = Self.extractor.interpretar(f.texto)
            if !Self.acierta(f, r) { fallos.append("«\(f.texto)» → \(r)") }
        }
        let aciertos = banco.frases.count - fallos.count
        print("[banco RF-01] \(aciertos)/\(banco.frases.count) frases bien interpretadas")
        for fallo in fallos { print("  fallo: \(fallo)") }
        #expect(Double(aciertos) / Double(banco.frases.count) >= 0.9)
    }

    @Test func atributosEnElOrdenDelIngles() {
        guard case .buscar(let p) = Self.extractor.interpretar("busca la cartera pequeña de cuero marrón oscuro") else {
            Issue.record("no reconoce la petición"); return
        }
        #expect(p.textoIngles == "small dark brown leather wallet")
        #expect(p.frase == "cartera pequeña de cuero marrón oscuro")
        #expect(p.sinTraducir.isEmpty)
    }

    @Test func complementoSinTraducirSeBuscaSinEl() {
        guard case .buscar(let p) = Self.extractor.interpretar("¿Dónde están las llaves del coche, por favor?") else {
            Issue.record("no reconoce la petición"); return
        }
        #expect(p.idDiccionario == "llaves")
        #expect(p.textoIngles == "keys")
        #expect(p.sinTraducir == ["del coche"])
        #expect(p.esSoloDiccionario)
    }

    @Test func colorQueTambienEsObjeto() {
        // «naranja» es fruta y color: detrás de otro objeto es atributo.
        guard case .buscar(let p) = Self.extractor.interpretar("la naranja") else { Issue.record("sin objeto"); return }
        #expect(p.idDiccionario == "naranja")
    }

    @Test func nombreMasLargoGana() {
        guard case .buscar(let p) = Self.extractor.interpretar("búscame el cepillo de dientes") else {
            Issue.record("sin objeto"); return
        }
        #expect(p.idDiccionario == "cepillo_dientes")
    }

    @Test func confirmarYNegarElFinDeLaBusqueda() {
        for frase in ["Ya lo tengo", "lo tengo", "Sí", "sí, lo tengo", "las tengo", "lo he encontrado", "encontradas",
                      "ya está", "la tengo en la mano, gracias", "ya los he cogido"] {
            #expect(Self.extractor.interpretar(frase) == .confirmar, "«\(frase)»")
        }
        for frase in ["No", "todavía no", "aún no lo tengo", "sigue buscando"] {
            #expect(Self.extractor.interpretar(frase) == .negar, "«\(frase)»")
        }
        // «No es esto» es otra cosa: lo que tiene delante no es el objeto (se descarta el sitio).
        for frase in ["No es esto", "no es eso", "eso no es", "ese no es", "esta no es", "no era eso",
                      "es otra cosa", "no es lo que busco", "oye, esto no es, gracias", "No es"] {
            #expect(Self.extractor.interpretar(frase) == .rechazar, "«\(frase)»")
        }
        // Siguen siendo peticiones de búsqueda.
        for frase in ["no encuentro mis gafas", "tengo que buscar las llaves", "no sé dónde está el móvil"] {
            guard case .buscar = Self.extractor.interpretar(frase) else {
                Issue.record("«\(frase)» debería ser una búsqueda"); continue
            }
        }
    }

    @Test func cancelarSinConfundirConPreposicion() {
        #expect(Self.extractor.interpretar("para") == .cancelar)
        #expect(Self.extractor.interpretar("Cancela, por favor") == .cancelar)
        guard case .buscar(let p) = Self.extractor.interpretar("busca la funda para las gafas") else {
            Issue.record("«para» como preposición no debe cancelar"); return
        }
        #expect(p.idDiccionario == "gafas")
    }

    @Test(arguments: ["¿Es esto?", "es esto", "¿Es esta mi taza?", "¿Son estas mis llaves?", "Compruébalo",
                      "oye, ¿es esto lo que busco?", "¿Estás seguro?", "Verifica, por favor"])
    func preguntasDeVerificacion(frase: String) {
        #expect(Self.extractor.interpretar(frase) == .verificar)
    }

    @Test(arguments: ["¿Qué hay delante?", "¿Qué ves?", "Descríbelo", "¿Qué es esto?", "¿Qué tengo delante de mí?",
                      "¿Qué hay alrededor?"])
    func preguntasDeDescripcion(frase: String) {
        #expect(Self.extractor.interpretar(frase) == .describir)
    }

    @Test func lasPeticionesNoSeConfundenConLaRutaLenta() {
        for frase in ["¿Dónde está esta taza?", "¿Qué hay de mis gafas?", "busca esto: la cartera",
                      "¿dónde están las llaves?", "¿Qué hay que buscar? las gafas"] {
            if case .buscar = Self.extractor.interpretar(frase) { continue }
            Issue.record("«\(frase)» debería ser una búsqueda")
        }
    }

    @Test func vacioYRuidoNoSeEntienden() {
        #expect(Self.extractor.interpretar("") == .noEntendida)
        #expect(Self.extractor.interpretar("¿¡ !?") == .noEntendida)
        #expect(Self.extractor.interpretar("Oye, por favor") == .noEntendida)
    }

    @Test func contratoExtraer() {
        #expect(Self.extractor.extraer(de: "¿Dónde están mis gafas negras?") == "gafas negras")
        #expect(Self.extractor.extraer(de: "cancela") == nil)
    }
}

@Suite("Planificador de la voz")
struct PlanificadorTests {
    let e = ExtractorTests.extractor

    @Test func objetoDelDiccionario() {
        let (a, aclaracion) = PlanificadorDeVoz.accion(para: e.interpretar("¿Dónde están mis gafas?"), codificadorListo: false)
        #expect(a == .buscarEnDiccionario(nombre: "gafas", dicho: "gafas"))
        #expect(aclaracion == nil)
    }

    @Test func atributosNecesitanElCodificador() {
        let i = e.interpretar("búscame la taza roja")
        #expect(PlanificadorDeVoz.accion(para: i, codificadorListo: true).0
                == .buscarConAtributos(textoIngles: "red mug", nombreBase: "taza", dicho: "taza roja"))
        let (sinModelo, aclaracion) = PlanificadorDeVoz.accion(para: i, codificadorListo: false)
        #expect(sinModelo == .buscarEnDiccionario(nombre: "taza", dicho: "taza"))
        #expect(aclaracion != nil)
    }

    @Test func fueraDelDiccionarioSeTraduce() {
        let i = e.interpretar("busca el destornillador amarillo")
        #expect(PlanificadorDeVoz.accion(para: i, codificadorListo: true).0 == .traducirYBuscar(frase: "destornillador amarillo"))
        // Sin codificador no se puede calcular el vector: se responde en vez de quedarse callado.
        #expect(PlanificadorDeVoz.accion(para: i, codificadorListo: false).0.aviso != nil)
    }

    @Test func limpiezaDeLaTraduccion() {
        #expect(TraductorApple.limpiar("The red diary.") == "red diary")
        #expect(TraductorApple.limpiar("A screwdriver") == "screwdriver")
        #expect(TraductorApple.limpiar("can-opener") == "can-opener")
    }

    @Test func complementoSeAclara() {
        let (a, aclaracion) = PlanificadorDeVoz.accion(para: e.interpretar("las llaves del coche"), codificadorListo: true)
        #expect(a == .buscarEnDiccionario(nombre: "llaves", dicho: "llaves del coche"))
        #expect(aclaracion?.contains("del coche") == true)
    }
}
