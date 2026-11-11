// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
@testable import Guiado
import Nucleo

@Suite("Árbitro de salida (AD-09)")
struct ArbitroTests {
    let arbitro = ArbitroDeSalida()

    @Test func peligroInterrumpeYVibraAlMaximo() {
        let d = arbitro.alCambiarObstaculo(de: EstadoObstaculo(),
                                           a: EstadoObstaculo(distancia: 0.2, tipo: "mesa", nivel: .peligro))
        #expect(d.voz == MensajeHablado("Cuidado, mesa a 20 centímetros", urgente: true))
        #expect(d.haptica?.intervalo == PatronHaptico.intervaloMinimo)
    }

    @Test func desconocidoNuncaEsSilencio() {
        let d = arbitro.alCambiarObstaculo(de: EstadoObstaculo(), a: .desconocido("Levanta el móvil"))
        #expect(d.haptica == .desconocido)
        #expect(d.haptica != .silencio)
        #expect(d.voz?.texto == "Levanta el móvil")
    }

    @Test func desconocidoSeAvisaUnaSolaVez() {
        let d = arbitro.alCambiarObstaculo(de: .desconocido("A"), a: .desconocido("B"))
        #expect(d.voz == nil)
    }

    @Test func caminoLibreCallaLaVibracion() {
        let d = arbitro.alCambiarObstaculo(de: EstadoObstaculo(distancia: 0.8, nivel: .precaucion),
                                           a: EstadoObstaculo())
        #expect(d.haptica == .silencio)
        #expect(d.voz == nil)
    }

    @Test func noRepiteSiNoEmpeora() {
        let anterior = EstadoObstaculo(distancia: 0.4, tipo: "pared", nivel: .peligro)
        let nuevo = EstadoObstaculo(distancia: 0.45, tipo: "pared", nivel: .peligro)
        #expect(arbitro.alCambiarObstaculo(de: anterior, a: nuevo).voz == nil)
    }

    @Test func sinVozSoloVibra() {
        var mudo = ArbitroDeSalida()
        mudo.vozActiva = false
        let d = mudo.alCambiarObstaculo(de: EstadoObstaculo(), a: EstadoObstaculo(distancia: 0.3, nivel: .peligro))
        #expect(d.voz == nil)
        #expect(d.haptica != nil)
    }

    @Test func objetoCallaConPeligroYRespetaLaSeparacion() {
        var a = ArbitroDeSalida(separacionAvisosObjeto: 3)
        let det = Deteccion(x: 0.4, y: 0.4, ancho: 0.2, alto: 0.2, puntuacion: 0.8, distancia: 0.6)
        let t0 = Date(timeIntervalSince1970: 1000)
        #expect(a.alDetectarObjeto(det, nombre: "gafas", obstaculo: EstadoObstaculo(nivel: .peligro), ahora: t0) == nil)
        #expect(a.alDetectarObjeto(det, nombre: "gafas", obstaculo: EstadoObstaculo(), ahora: t0)?.texto
                == "Gafas, delante de ti, a 60 centímetros")
        #expect(a.alDetectarObjeto(det, nombre: "gafas", obstaculo: EstadoObstaculo(), ahora: t0 + 1) == nil)
        #expect(a.alDetectarObjeto(det, nombre: "gafas", obstaculo: EstadoObstaculo(), ahora: t0 + 4) != nil)
    }
}
