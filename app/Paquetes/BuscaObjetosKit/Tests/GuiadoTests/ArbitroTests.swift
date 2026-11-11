// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
@testable import Guiado
import Nucleo

@Suite("Árbitro de salida (AD-09)")
struct ArbitroTests {
    var arbitro = ArbitroDeSalida()

    @Test mutating func peligroInterrumpeYVibraAlMaximo() {
        let d = arbitro.alCambiarObstaculo(de: EstadoObstaculo(),
                                           a: EstadoObstaculo(distancia: 0.2, tipo: "mesa", nivel: .peligro))
        #expect(d.voz == MensajeHablado("Cuidado, mesa a 20 centímetros", urgente: true))
        #expect(d.haptica?.intervalo == PatronHaptico.intervaloMinimo)
    }

    @Test mutating func desconocidoNuncaEsSilencio() {
        let d = arbitro.alCambiarObstaculo(de: EstadoObstaculo(), a: .desconocido("Levanta el móvil"))
        #expect(d.haptica == .desconocido)
        #expect(d.haptica != .silencio)
        #expect(d.voz?.texto == "Levanta el móvil")
    }

    @Test mutating func desconocidoSeAvisaUnaSolaVez() {
        let d = arbitro.alCambiarObstaculo(de: .desconocido("A"), a: .desconocido("B"))
        #expect(d.voz == nil)
    }

    @Test mutating func caminoLibreCallaLaVibracion() {
        let d = arbitro.alCambiarObstaculo(de: EstadoObstaculo(distancia: 0.8, nivel: .precaucion),
                                           a: EstadoObstaculo())
        #expect(d.haptica == .silencio)
        #expect(d.voz == nil)
    }

    @Test mutating func noRepiteSiNoEmpeora() {
        let t0 = Date(timeIntervalSince1970: 1000)
        let anterior = EstadoObstaculo(distancia: 0.4, tipo: "pared", nivel: .peligro)
        let nuevo = EstadoObstaculo(distancia: 0.45, tipo: "pared", nivel: .peligro)
        #expect(arbitro.alCambiarObstaculo(de: EstadoObstaculo(), a: anterior, ahora: t0).voz != nil)
        #expect(arbitro.alCambiarObstaculo(de: anterior, a: nuevo, ahora: t0 + 2).voz == nil)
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

    @Test func noRepiteCuandoLaClasificacionParpadea() {
        var a = ArbitroDeSalida()
        let t0 = Date(timeIntervalSince1970: 1000)
        let mesa = EstadoObstaculo(distancia: 0.4, tipo: "mesa", nivel: .peligro)
        let sinTipo = EstadoObstaculo(distancia: 0.42, tipo: nil, nivel: .peligro)
        let precaucion = EstadoObstaculo(distancia: 0.55, tipo: "mesa", nivel: .precaucion)
        #expect(a.alCambiarObstaculo(de: EstadoObstaculo(), a: mesa, ahora: t0).voz != nil)
        // Parpadeos durante 8 s: mesa ⇄ sin clasificar ⇄ precaución. Ningún aviso más.
        var anterior = mesa
        for (i, estado) in [sinTipo, mesa, precaucion, mesa, sinTipo, mesa, precaucion, mesa].enumerated() {
            #expect(a.alCambiarObstaculo(de: anterior, a: estado, ahora: t0 + Double(i + 1)).voz == nil)
            anterior = estado
        }
        // Pasados 10 s sin avisar, se recuerda.
        #expect(a.alCambiarObstaculo(de: anterior, a: sinTipo, ahora: t0 + 11).voz?.texto == "Cuidado, mesa a 40 centímetros")
    }

    @Test func avisaDeOtroObstaculo() {
        var a = ArbitroDeSalida()
        let t0 = Date(timeIntervalSince1970: 1000)
        _ = a.alCambiarObstaculo(de: EstadoObstaculo(), a: EstadoObstaculo(distancia: 0.4, tipo: "mesa", nivel: .peligro), ahora: t0)
        let pared = EstadoObstaculo(distancia: 0.45, tipo: "pared", nivel: .peligro)
        #expect(a.alCambiarObstaculo(de: EstadoObstaculo(distancia: 0.4, tipo: "mesa", nivel: .peligro), a: pared,
                                     ahora: t0 + 2).voz?.texto == "Cuidado, pared a 50 centímetros")
    }

    @Test func modoInspeccionAnunciaElObjetoSobreLaMesa() {
        var a = ArbitroDeSalida()
        let t0 = Date(timeIntervalSince1970: 1000)
        let mesa = EstadoObstaculo(distancia: 0.3, tipo: "mesa", nivel: .peligro)
        let raton = Deteccion(x: 0.45, y: 0.6, ancho: 0.1, alto: 0.08, puntuacion: 0.8, distancia: 0.45)
        #expect(a.alDetectarObjeto(raton, nombre: "ratón", obstaculo: mesa, ahora: t0)?.texto
                == "Ratón, delante de ti, a 50 centímetros")
        #expect(a.enInspeccion(t0 + 1))
        // En inspección la mesa no se anuncia y vibra suave.
        let d = a.alCambiarObstaculo(de: EstadoObstaculo(), a: mesa, ahora: t0 + 1)
        #expect(d.voz == nil)
        #expect(d.haptica?.intensidad == 0.5)
        #expect(!a.enInspeccion(t0 + 3))
    }

    @Test func modoInspeccionNoIgnoraLoPegadoNiLasParedes() {
        var a = ArbitroDeSalida()
        let t0 = Date(timeIntervalSince1970: 1000)
        let raton = Deteccion(x: 0.45, y: 0.6, ancho: 0.1, alto: 0.08, puntuacion: 0.8, distancia: 0.45)
        let pegado = EstadoObstaculo(distancia: 0.1, tipo: nil, nivel: .peligro)
        #expect(a.alDetectarObjeto(raton, nombre: "ratón", obstaculo: pegado, ahora: t0) == nil)
        let pared = EstadoObstaculo(distancia: 0.3, tipo: "pared", nivel: .peligro)
        #expect(a.alDetectarObjeto(raton, nombre: "ratón", obstaculo: pared, ahora: t0 + 5) == nil)
        #expect(a.alCambiarObstaculo(de: EstadoObstaculo(), a: pared, ahora: t0 + 5).voz != nil)
    }

    @Test func objetoLejanoNoActivaLaInspeccion() {
        var a = ArbitroDeSalida()
        let t0 = Date(timeIntervalSince1970: 1000)
        let lejos = Deteccion(x: 0.45, y: 0.6, ancho: 0.1, alto: 0.08, puntuacion: 0.8, distancia: 1.5)
        _ = a.alDetectarObjeto(lejos, nombre: "ratón", obstaculo: EstadoObstaculo(), ahora: t0)
        #expect(!a.enInspeccion(t0))
    }
}
