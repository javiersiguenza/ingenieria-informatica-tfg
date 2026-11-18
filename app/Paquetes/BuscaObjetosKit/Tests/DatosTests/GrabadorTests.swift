// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Pruebas del registro de una búsqueda (RF-10, D12): resumen de latencias, hitos, avisos, filtro de
// tamaño, tope de eventos y lo que NO se guarda (RNF-12). El último bloque fija el contrato con el
// servidor: el lote que produce la app es, byte a byte en su contenido, el fichero
// servidor/tests/contrato/lote_de_la_app.json que las pruebas del servidor envían a la API y leen
// con las vistas de los paneles.

import Foundation
import Nucleo
import Testing
@testable import Datos

enum Ejemplos {
    static let inicio = Date(timeIntervalSince1970: 1_794_564_000)  // 2026-11-13T10:00:00Z
    static let gafas = ConsultaDeObjeto(nombre: "mis gafas", textoIngles: "glasses", vector: [], umbral: 0.3,
                                        rangoTamano: 0.1...0.2, origen: .diccionario)
    static let libre = ConsultaDeObjeto(nombre: "mi pluma de insulina", textoIngles: "my insulin pen", vector: [],
                                        umbral: 0.245)

    static func visto(_ confianza: Float = 0.7, a distancia: Float = 1.5, hito: SenalDeHito? = nil) -> MedidasDeFotograma {
        MedidasDeFotograma(msPreparacion: 2, msModelo: 13, msFiltros: 1, msFusion: 0.2, msArbitro: 0.1, msTotal: 40,
                           confianza: confianza, distancia: distancia, hito: hito)
    }

    static func noVisto(descartados: Int = 0, hito: SenalDeHito? = nil) -> MedidasDeFotograma {
        MedidasDeFotograma(msPreparacion: 2, msModelo: 13, msFiltros: 1, msFusion: 0.2, msArbitro: 0.1, msTotal: 40,
                           descartadosPorTamano: descartados, hito: hito)
    }

    /// Una búsqueda completa y determinista: es la del lote de contrato.
    static func busquedaDeContrato() -> SesionDeMetricas {
        var g = GrabadorDeSesion(id: UUID(uuidString: "0B0F4C0E-6C58-4A4E-9A52-3D4B3C0C7F11")!, inicio: inicio,
                                 consulta: gafas, escenarioID: nil)
        g.latencia(.codificador, milisegundos: 0.4)
        g.aviso(nivel: .precaucion, clase: "mesa", distancia: 0.82, t: 0.5)
        for i in 0..<20 {  // 2 s buscando: en los primeros fotogramas se descarta un candidato por tamaño
            g.latencia(.obstaculos, milisegundos: 3 + Double(i % 4))
            g.fotograma(MedidasDeFotograma(msPreparacion: 2.1, msModelo: 13 + Double(i % 5), msFiltros: 0.6,
                                           msFusion: 0.2, msArbitro: 0.1, msTotal: 38 + Double(i),
                                           descartadosPorTamano: i < 6 ? 1 : 0), t: 0.1 * Double(i + 1))
        }
        g.fotograma(visto(0.71, a: 1.8, hito: .localizado), t: 2.1)
        g.fotograma(visto(0.74, a: 1.2), t: 3.0)
        g.fotograma(noVisto(hito: .perdido), t: 6.0)
        g.fotograma(visto(0.69, a: 0.9, hito: .localizado), t: 8.0)
        g.aviso(nivel: .peligro, clase: "Pared", distancia: 0.31, t: 9.0)
        g.fotograma(visto(0.83, a: 0.25, hito: .encontrado), t: 12.0)
        return g.cerrar(resultado: .encontrado, t: 18.4)
    }
}

@Suite("Resumen de latencias")
struct ResumenDeLatenciasTests {
    @Test func percentilesPorRangoMasCercano() {
        var r = ResumenDeLatencias()
        for ms in 1...100 { r.anadir(Double(ms)) }
        #expect(r.n == 100)
        #expect(r.media == 50.5)
        #expect(r.percentil(50) == 50)
        #expect(r.percentil(95) == 95)
        #expect(r.percentil(100) == 100)
        #expect(r.maximo == 100)
    }

    @Test func unaSolaMedida() {
        var r = ResumenDeLatencias()
        r.anadir(20)
        #expect(r.percentil(50) == 20)
        #expect(r.percentil(95) == 20)
    }

    @Test func elOrdenDeLlegadaNoImporta() {
        var r = ResumenDeLatencias()
        for ms in [200.0, 10, 30, 20] { r.anadir(ms) }
        #expect(r.percentil(50) == 20)
        #expect(r.percentil(95) == 200)  // con pocas medidas el percentil 95 es el peor caso
    }

    @Test func sinMedidasNoHayResumen() {
        var r = ResumenDeLatencias()
        r.anadir(.nan); r.anadir(-1); r.anadir(.infinity)
        #expect(r.n == 0)
        #expect(r.media == nil)
        #expect(r.percentil(95) == nil)
    }

    @Test func pasadoElTopeSiguenExactasLaCuentaLaMediaYElMaximo() {
        var r = ResumenDeLatencias()
        for _ in 0..<ResumenDeLatencias.maximoDeMuestras { r.anadir(10) }
        r.anadir(500)
        #expect(r.n == ResumenDeLatencias.maximoDeMuestras + 1)
        #expect(r.maximo == 500)
        #expect(r.percentil(100) == 10)  // los percentiles salen de las primeras medidas
    }
}

@Suite("Registro de una búsqueda (RF-10)")
struct GrabadorTests {
    @Test func resumeLasLatenciasPorEtapaAlCerrar() throws {
        var g = GrabadorDeSesion(inicio: Ejemplos.inicio, consulta: Ejemplos.gafas)
        for i in 1...100 {
            g.fotograma(MedidasDeFotograma(msPreparacion: 2, msModelo: 13, msFiltros: 1, msFusion: 0.2,
                                           msArbitro: 0.1, msTotal: Double(i)), t: Double(i) / 30)
        }
        let sesion = g.cerrar(resultado: .cancelado, t: 100.0 / 30)
        let total = try #require(sesion.latencia(.total))
        #expect(total.datos == ["etapa": .codigo("total"), "n": .entero(100), "media_ms": .numero(50.5),
                                "p50_ms": .numero(50), "p95_ms": .numero(95), "max_ms": .numero(100)])
        #expect(total.tMs == sesion.duracionMs)
        #expect(sesion.latencia(.detector)?.datos["p95_ms"] == .numero(13))
        // Etapas sin medidas no generan evento; no hay un evento por fotograma.
        #expect(sesion.latencia(.traduccion) == nil)
        #expect(sesion.eventos.count == 6)
        #expect(sesion.fpsMedio == 30)
    }

    @Test func sinMedidaDelTotalNoSeInventa() {
        var g = GrabadorDeSesion(inicio: Ejemplos.inicio, consulta: Ejemplos.gafas)
        g.fotograma(MedidasDeFotograma(msPreparacion: 2, msModelo: 13), t: 0.1)
        #expect(g.cerrar(resultado: .cancelado, t: 0.2).latencia(.total) == nil)
    }

    @Test func hitosDeLaBusqueda() {
        let sesion = Ejemplos.busquedaDeContrato()
        let hitos = sesion.eventos(.deteccion).map { "\($0.tMs) \($0.datos["hito"]!)" }
        #expect(hitos == ["2100 codigo(\"localizado\")", "6000 codigo(\"perdido\")",
                          "8000 codigo(\"recuperado\")", "12000 codigo(\"alcance\")"])
        let localizado = sesion.eventos(.deteccion)[0]
        #expect(localizado.datos["confianza"] == .numero(0.71))
        #expect(localizado.datos["distancia_m"] == .numero(1.8))
        #expect(sesion.eventos(.deteccion)[1].datos["confianza"] == nil)  // perdido: no hay detección
    }

    @Test func localizadoSeAnotaAunqueElArbitroNoLoSenale() {
        // Con un peligro delante el árbitro calla la señal; para las métricas el detector ya lo localizó.
        var g = GrabadorDeSesion(inicio: Ejemplos.inicio, consulta: Ejemplos.gafas)
        g.fotograma(Ejemplos.visto(), t: 1)
        g.fotograma(Ejemplos.visto(), t: 1.1)
        let sesion = g.cerrar(resultado: .cancelado, t: 2)
        #expect(sesion.eventos(.deteccion).map(\.datos["hito"]) == [.codigo("localizado")])
    }

    @Test func avisosConCodigosYSinElCaminoLibre() {
        var g = GrabadorDeSesion(inicio: Ejemplos.inicio, consulta: Ejemplos.gafas)
        g.aviso(nivel: .libre, clase: nil, distancia: nil, t: 0.1)
        g.aviso(nivel: .desconocido, clase: nil, distancia: nil, t: 0.2)
        g.aviso(nivel: .peligro, clase: "Mesa de centro", distancia: 0.456, t: 0.3)
        let avisos = g.cerrar(resultado: .cancelado, t: 1).eventos(.aviso)
        #expect(avisos.map(\.datos) == [
            ["nivel": .codigo("desconocido"), "clase": .codigo("ninguna")],
            ["nivel": .codigo("peligro"), "clase": .codigo("mesa_de_centro"), "distancia_m": .numero(0.46)],
        ])
    }

    @Test func elFiltroDeTamanoSeResumePorRachas() {
        var g = GrabadorDeSesion(inicio: Ejemplos.inicio, consulta: Ejemplos.gafas)
        // Racha 1: 3 fotogramas con 1, 2 y 1 candidatos descartados; un hueco corto no la corta.
        g.fotograma(Ejemplos.noVisto(descartados: 1), t: 1.0)
        g.fotograma(Ejemplos.noVisto(descartados: 2), t: 1.1)
        g.fotograma(Ejemplos.noVisto(), t: 1.5)
        g.fotograma(Ejemplos.noVisto(descartados: 1), t: 1.8)
        // Más de 1 s sin descartes la cierra; después empieza otra, que se cierra con la búsqueda.
        g.fotograma(Ejemplos.noVisto(), t: 3.0)
        g.fotograma(Ejemplos.noVisto(descartados: 4), t: 5.0)
        let rachas = g.cerrar(resultado: .cancelado, t: 6).eventos(.verificacion)
        #expect(rachas.map(\.tMs) == [1000, 5000])
        #expect(rachas[0].datos == ["metodo": .codigo("tamano"), "veredicto": .codigo("rechazado"),
                                    "fotogramas": .entero(3), "candidatos": .entero(4), "episodio_ms": .entero(800)])
        #expect(rachas[1].datos["candidatos"] == .entero(4))
    }

    @Test func candidatoAceptadoSoloSiElObjetoTieneRangoDeTamano() {
        var conRango = GrabadorDeSesion(inicio: Ejemplos.inicio, consulta: Ejemplos.gafas)
        var sinRango = GrabadorDeSesion(inicio: Ejemplos.inicio, consulta: Ejemplos.libre)
        for t in [1.0, 1.1, 1.2, 4.0] {  // se ve, parpadea y se vuelve a ver al cabo de un rato
            conRango.fotograma(Ejemplos.visto(), t: t)
            sinRango.fotograma(Ejemplos.visto(), t: t)
        }
        let aceptados = conRango.cerrar(resultado: .cancelado, t: 5).eventos(.verificacion)
        #expect(aceptados.map(\.tMs) == [1000, 4000])
        #expect(aceptados[0].datos == ["metodo": .codigo("tamano"), "veredicto": .codigo("aceptado")])
        #expect(sinRango.cerrar(resultado: .cancelado, t: 5).eventos(.verificacion).isEmpty)
    }

    @Test func nuncaSuperaElTopeDeEventosDelServidor() throws {
        var g = GrabadorDeSesion(inicio: Ejemplos.inicio, consulta: Ejemplos.gafas)
        for etapa in EtapaDeLatencia.allCases { g.latencia(etapa, milisegundos: 5) }
        for i in 0..<700 { g.aviso(nivel: i % 2 == 0 ? .peligro : .precaucion, clase: "mesa", distancia: 0.3, t: Double(i)) }
        let sesion = g.cerrar(resultado: .cancelado, t: 700)
        #expect(sesion.eventos.count == GrabadorDeSesion.maximoDeEventos)
        #expect(sesion.eventos(.latencia).count == EtapaDeLatencia.allCases.count)  // los resúmenes no se pierden
        let caben = GrabadorDeSesion.maximoDeEventos - EtapaDeLatencia.allCases.count
        #expect(try #require(sesion.latencia(.total)).datos["sucesos_descartados"] == .entero(700 - caben))
    }

    @Test func laRutaLentaGuardaSoloElVeredictoYElTiempo() throws {
        var g = GrabadorDeSesion(inicio: Ejemplos.inicio, consulta: Ejemplos.gafas)
        g.verificacionVisual(.no, conDeteccion: true, milisegundos: 812.4, t: 3)
        g.verificacionVisual(.si, conDeteccion: false, milisegundos: 640, t: 6)
        let sesion = g.cerrar(resultado: .cancelado, t: 8)
        let eventos = sesion.eventos(.verificacion)
        #expect(eventos.map(\.tMs) == [3000, 6000])
        #expect(eventos[0].datos == ["metodo": .codigo("vlm"), "veredicto": .codigo("no"),
                                     "con_deteccion": .logico(true), "ms": .entero(812)])
        #expect(eventos[1].datos["veredicto"] == .codigo("si"))
        let vlm = try #require(sesion.latencia(.vlm))
        #expect(vlm.datos["n"] == .entero(2))
    }

    @Test func duracionYFotogramasPorSegundo() {
        var g = GrabadorDeSesion(inicio: Ejemplos.inicio, consulta: Ejemplos.gafas)
        for i in 0..<57 { g.fotograma(Ejemplos.noVisto(), t: Double(i) / 28.5) }
        let sesion = g.cerrar(resultado: .tiempo, t: 2)
        #expect(sesion.duracionMs == 2000)
        #expect(sesion.fpsMedio == 28.5)
        #expect(sesion.resultado == .tiempo)
        // Una búsqueda de menos de un segundo no da una cadencia fiable.
        var corta = GrabadorDeSesion(inicio: Ejemplos.inicio, consulta: Ejemplos.gafas)
        corta.fotograma(Ejemplos.noVisto(), t: 0.1)
        #expect(corta.cerrar(resultado: .cancelado, t: 0.2).fpsMedio == nil)
    }
}

@Suite("Lo que no se guarda (RNF-12)")
struct MinimizacionTests {
    @Test func elObjetoSoloSeGuardaSiEsDelDiccionario() {
        let delDiccionario = GrabadorDeSesion(inicio: Ejemplos.inicio, consulta: Ejemplos.gafas)
        #expect(delDiccionario.objetoEn == "glasses")
        #expect(delDiccionario.origen == .diccionario)
        // Lo que el usuario describe con sus palabras puede revelar datos de salud: no se guarda.
        let descrito = GrabadorDeSesion(inicio: Ejemplos.inicio, consulta: Ejemplos.libre)
        #expect(descrito.objetoEn == nil)
        #expect(descrito.origen == .codificador)
        var personal = Ejemplos.libre
        personal.origen = .personal
        #expect(GrabadorDeSesion(inicio: Ejemplos.inicio, consulta: personal).objetoEn == nil)
    }

    @Test func unaConsultaSinOrigenDeclaradoSeTrataComoDescripcionLibre() {
        let consulta = ConsultaDeObjeto(nombre: "x", textoIngles: "glasses", vector: [], umbral: 0.3)
        #expect(consulta.origen == .codificador)
    }

    @Test func niElNombreDichoNiElVectorSalenEnElJSON() throws {
        var consulta = Ejemplos.gafas
        consulta.nombre = "las gafas de la abuela Carmen"
        consulta.vector = [0.123456, 0.654321]
        var g = GrabadorDeSesion(inicio: Ejemplos.inicio, consulta: consulta)
        g.fotograma(Ejemplos.visto(), t: 1)
        let json = String(decoding: try CodificacionDeMetricas.codificar(g.cerrar(resultado: .cancelado, t: 2)), as: UTF8.self)
        #expect(!json.contains("abuela"))
        #expect(!json.contains("123456"))
        #expect(json.contains("\"objeto_en\":\"glasses\""))
    }

    @Test func variasFormulacionesSeQuedanEnLaPrimera() {
        #expect(Codigo.objeto("mug|cup") == "mug")
        #expect(Codigo.objeto("Remote Control") == "remote control")
        #expect(Codigo.objeto("t-shirt") == "t-shirt")
        #expect(Codigo.objeto("gafas de señora") == nil)  // fuera del formato: no se envía
        #expect(Codigo.objeto(String(repeating: "a", count: 41)) == nil)
        #expect(Codigo.objeto("") == nil)
    }

    @Test func codigosDeLosDatos() {
        #expect(Codigo.normalizar("Mesa") == "mesa")
        #expect(Codigo.normalizar("sin clasificar") == "sin_clasificar")
        #expect(Codigo.normalizar("  ¡Sofá-cama!  ") == "sofa_cama")
        #expect(Codigo.normalizar("¿?") == nil)
        #expect(Codigo.normalizar(String(repeating: "x", count: 50))?.count == 32)
    }

    @Test func todosLosDatosCumplenElFormatoDelServidor() {
        let sesion = Ejemplos.busquedaDeContrato()
        #expect(sesion.eventos.count <= 500)
        for evento in sesion.eventos {
            #expect(evento.datos.count <= 16)
            #expect((0...86_400_000).contains(evento.tMs))
            for (clave, valor) in evento.datos {
                #expect(clave.wholeMatch(of: #/[a-z][a-z0-9_]{0,31}/#) != nil)
                if case .codigo(let texto) = valor { #expect(texto.wholeMatch(of: #/[a-z0-9_]{1,32}/#) != nil) }
                if case .numero(let n) = valor { #expect(n.isFinite && abs(n) <= 1e12) }
            }
        }
    }
}

@Suite("Contrato con el servidor")
struct ContratoTests {
    /// servidor/tests/contrato/lote_de_la_app.json, a partir de la ruta de este fichero.
    static let fichero = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("servidor/tests/contrato/lote_de_la_app.json")

    static func lote() throws -> Data {
        CodificacionDeMetricas.lote([try CodificacionDeMetricas.codificar(Ejemplos.busquedaDeContrato())])
    }

    /// El lote que genera la app es el que las pruebas del servidor envían a la API y leen con las
    /// vistas de los paneles (servidor/tests/test_contrato_app.py). Si la app cambia una clave, esta
    /// prueba falla hasta regenerar el fichero (REGENERAR_CONTRATO=1) y entonces falla la del
    /// servidor si la vista no la lee.
    @Test func elLoteDeLaAppEsElQuePruebaElServidor() throws {
        let generado = try Self.lote()
        if ProcessInfo.processInfo.environment["REGENERAR_CONTRATO"] == "1" {
            let legible = try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: generado),
                                                     options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try FileManager.default.createDirectory(at: Self.fichero.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (legible + Data("\n".utf8)).write(to: Self.fichero)
        }
        let guardado = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.fichero)) as? NSDictionary
        let actual = try JSONSerialization.jsonObject(with: generado) as? NSDictionary
        #expect(actual != nil && actual == guardado)
    }

    @Test func elJSONVuelveALeerseIgual() throws {
        let sesion = Ejemplos.busquedaDeContrato()
        #expect(try CodificacionDeMetricas.decodificar(CodificacionDeMetricas.codificar(sesion)) == sesion)
    }

    @Test func fechaConZonaYCamposOpcionalesAusentes() throws {
        var g = GrabadorDeSesion(inicio: Ejemplos.inicio, consulta: Ejemplos.libre)
        g.fotograma(Ejemplos.noVisto(), t: 0.1)
        let json = String(decoding: try CodificacionDeMetricas.codificar(g.cerrar(resultado: .cancelado, t: 0.5)), as: UTF8.self)
        #expect(json.contains("\"inicio\":\"2026-11-13T10:00:00Z\""))
        #expect(json.contains("\"origen_vector\":\"codificador\""))
        for ausente in ["objeto_en", "escenario_id", "fps_medio"] { #expect(!json.contains(ausente)) }
    }
}
