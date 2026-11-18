// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only

import Testing
@testable import Nucleo

@Suite("Ruta lenta: pregunta, recorte y respuesta del modelo de visión y lenguaje (RF-07, D14)")
struct PreguntaVisualTests {
    private func dentro(_ r: RegionNormalizada) -> Bool {
        r.x >= 0 && r.y >= 0 && r.x + r.ancho <= 1 + 1e-9 && r.y + r.alto <= 1 + 1e-9
    }

    @Test func laPreguntaEsLaDeLaEvaluacion() {
        #expect(PreguntaVisual.verificacion(objetoIngles: "mouse", hayDeteccion: true)
                == "Is this a mouse? Answer yes or no.")
        #expect(PreguntaVisual.verificacion(objetoIngles: "black glasses", hayDeteccion: false)
                == "Is there a black glasses in this image? Answer yes or no.")
    }

    @Test(arguments: [
        ("Yes", VeredictoVisual.si), ("yes.", .si), ("Yes, it is a mouse.", .si), ("**Yes**", .si),
        ("  \nYES", .si), ("No", .no), ("no.", .no), ("No, it is a keyboard", .no),
        ("Nope", .dudoso), ("It is a mouse", .dudoso), ("", .dudoso), ("Not sure", .dudoso),
        ("Yesterday", .dudoso), ("Noun", .dudoso),
    ])
    func veredictoPorLaPrimeraPalabra(respuesta: String, esperado: VeredictoVisual) {
        #expect(PreguntaVisual.veredicto(de: respuesta) == esperado)
    }

    @Test func sinDeteccionSeMiraElCentro() {
        #expect(PreguntaVisual.region(para: nil) == PreguntaVisual.centro)
        #expect(dentro(PreguntaVisual.centro))
    }

    @Test func laCajaSeAmpliaUnMargenPorLado() {
        let d = Deteccion(x: 0.4, y: 0.4, ancho: 0.2, alto: 0.2, puntuacion: 0.8, distancia: 0.5)
        let r = PreguntaVisual.region(para: d)
        #expect(abs(r.ancho - 0.4) < 1e-9 && abs(r.alto - 0.4) < 1e-9)
        #expect(abs(r.x - 0.3) < 1e-9 && abs(r.y - 0.3) < 1e-9)
    }

    @Test func unaCajaDiminutaTieneUnLadoMinimo() {
        let d = Deteccion(x: 0.5, y: 0.5, ancho: 0.01, alto: 0.01, puntuacion: 0.5, distancia: 2)
        let r = PreguntaVisual.region(para: d, aspecto: 0.75)
        #expect(abs(r.ancho - PreguntaVisual.ladoMinimo) < 1e-9)
        #expect(abs(r.alto - PreguntaVisual.ladoMinimo * 0.75) < 1e-9)
        // Sigue centrada en la caja.
        #expect(abs(r.x + r.ancho / 2 - 0.505) < 1e-9)
    }

    @Test func enElBordeSeDesplazaSinSalirseNiEncoger() {
        let esquina = Deteccion(x: 0.9, y: 0.0, ancho: 0.1, alto: 0.1, puntuacion: 0.7, distancia: 1)
        let r = PreguntaVisual.region(para: esquina)
        #expect(dentro(r))
        #expect(abs(r.ancho - 0.2) < 1e-9)
        #expect(r.x + r.ancho <= 1 && r.y == 0)
    }

    @Test func unaCajaCasiDeTodaLaImagenNoPasaDeLaImagen() {
        let grande = Deteccion(x: 0.05, y: 0.05, ancho: 0.9, alto: 0.9, puntuacion: 0.9, distancia: 0.2)
        #expect(PreguntaVisual.region(para: grande) == .completa)
    }

    @Test func enCoreImageElOrigenEstaAbajo() {
        let r = RegionNormalizada(x: 0.25, y: 0.1, ancho: 0.5, alto: 0.2)
        let p = r.enPixelesCoreImage(ancho: 1440, alto: 1920)
        #expect(p.x == 360 && p.ancho == 720)
        #expect(abs(p.y - 0.7 * 1920) < 1e-6 && abs(p.alto - 384) < 1e-6)
        let completa = RegionNormalizada.completa.enPixelesCoreImage(ancho: 1440, alto: 1920)
        #expect(completa.x == 0 && completa.y == 0 && completa.ancho == 1440 && completa.alto == 1920)
    }

    @Test func cadaVeredictoTieneSuFrase() {
        for v in VeredictoVisual.allCases {
            #expect(!PreguntaVisual.frase(v, hayDeteccion: true).isEmpty)
            #expect(!PreguntaVisual.frase(v, hayDeteccion: false).isEmpty)
        }
        #expect(PreguntaVisual.frase(.no, hayDeteccion: true).contains("Sigo buscando"))
    }
}
