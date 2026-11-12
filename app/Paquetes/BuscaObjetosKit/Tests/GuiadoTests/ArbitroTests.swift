// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
@testable import Guiado
import Nucleo

private let t0 = Date(timeIntervalSince1970: 1000)

/// Ratón centrado, como en el vídeo de la prueba del 2026-11-11.
private func raton(_ distancia: Float?, x: Double = 0.4) -> Deteccion {
    Deteccion(x: x, y: 0.5, ancho: 0.2, alto: 0.15, puntuacion: 0.88, distancia: distancia)
}

@Suite("Árbitro: obstáculos (AD-09, RF-06)")
struct ArbitroObstaculosTests {
    @Test func peligroInterrumpeYVibraAlMaximo() {
        var a = ArbitroDeSalida()
        let d = a.alCambiarObstaculo(de: EstadoObstaculo(),
                                     a: EstadoObstaculo(distancia: 0.2, tipo: "mesa", nivel: .peligro), ahora: t0)
        #expect(d.voz == MensajeHablado("Cuidado, mesa a 20 centímetros", urgente: true))
        #expect(d.haptica.intervalo == PatronHaptico.intervaloMinimo)
        #expect(d.haptica.intensidad == 1.0)
    }

    @Test func desconocidoNuncaEsSilencio() {
        var a = ArbitroDeSalida()
        let d = a.alCambiarObstaculo(de: EstadoObstaculo(), a: .desconocido("Levanta el móvil"), ahora: t0)
        #expect(d.haptica == .desconocido)
        #expect(d.voz?.texto == "Levanta el móvil")
        #expect(a.alCambiarObstaculo(de: .desconocido("A"), a: .desconocido("B"), ahora: t0 + 1).voz == nil)
    }

    @Test func caminoLibreCallaLaVibracion() {
        var a = ArbitroDeSalida()
        let d = a.alCambiarObstaculo(de: EstadoObstaculo(distancia: 0.8, nivel: .precaucion), a: EstadoObstaculo(), ahora: t0)
        #expect(d.haptica == .silencio)
        #expect(d.voz == nil)
    }

    @Test func sinVozSoloVibra() {
        var a = ArbitroDeSalida()
        a.vozActiva = false
        let d = a.alCambiarObstaculo(de: EstadoObstaculo(), a: EstadoObstaculo(distancia: 0.3, nivel: .peligro), ahora: t0)
        #expect(d.voz == nil)
        #expect(d.haptica.intervalo != nil)
    }

    @Test func noRepiteCuandoLaClasificacionParpadea() {
        var a = ArbitroDeSalida()
        let mesa = EstadoObstaculo(distancia: 0.4, tipo: "mesa", nivel: .peligro)
        let sinTipo = EstadoObstaculo(distancia: 0.42, tipo: nil, nivel: .peligro)
        let precaucion = EstadoObstaculo(distancia: 0.55, tipo: "mesa", nivel: .precaucion)
        #expect(a.alCambiarObstaculo(de: EstadoObstaculo(), a: mesa, ahora: t0).voz != nil)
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
        let mesa = EstadoObstaculo(distancia: 0.4, tipo: "mesa", nivel: .peligro)
        _ = a.alCambiarObstaculo(de: EstadoObstaculo(), a: mesa, ahora: t0)
        let pared = EstadoObstaculo(distancia: 0.45, tipo: "pared", nivel: .peligro)
        #expect(a.alCambiarObstaculo(de: mesa, a: pared, ahora: t0 + 2).voz?.texto == "Cuidado, pared a 50 centímetros")
    }

    @Test func pegadoALaCamaraSeDiceComoTal() {
        var a = ArbitroDeSalida()
        let pegado = EstadoObstaculo(distancia: 0.08, tipo: nil, nivel: .peligro, pegadoACamara: true)
        #expect(a.alCambiarObstaculo(de: EstadoObstaculo(), a: pegado, ahora: t0).voz?.texto
                == "Cuidado, algo pegado a la cámara")
    }
}

@Suite("Árbitro: guiado hacia el objeto (RF-04, RF-05, RF-18)")
struct ArbitroGuiadoTests {
    /// El caso del vídeo: apuntando al ratón sobre la mesa, el monitor da «mesa a 0,11 m» (distancia
    /// horizontal al borde) y el ratón está a 0,22–0,33 m. Debe guiar, no bloquear.
    @Test func guiaAunqueLaMesaEsteAOnceCentimetros() {
        var a = ArbitroDeSalida()
        let mesa = EstadoObstaculo(distancia: 0.11, tipo: "mesa", nivel: .peligro)
        _ = a.alCambiarObstaculo(de: EstadoObstaculo(), a: mesa, ahora: t0)
        let d = a.alDetectarObjeto(raton(0.45), nombre: "ratón", ahora: t0 + 1)
        #expect(d.voz?.texto == "Ratón, delante de ti, a 50 centímetros")
        #expect(a.enInspeccion(t0 + 1))
        // La vibración es la del guiado, no la alarma de la mesa.
        let ritmo = PatronHaptico.intervalo(paraDistancia: 0.45, maxima: a.distanciaGuiadoMaxima)
        #expect(d.haptica == SalidaHaptica(intervalo: ritmo, intensidad: 1.0))
        // Y la mesa ya no se anuncia mientras se inspecciona.
        #expect(a.alCambiarObstaculo(de: mesa, a: EstadoObstaculo(distancia: 0.12, tipo: nil, nivel: .peligro),
                                     ahora: t0 + 2).voz == nil)
    }

    @Test func sigueGuiandoCadaPocosSegundos() {
        var a = ArbitroDeSalida(separacionAvisosObjeto: 3)
        #expect(a.alDetectarObjeto(raton(1.2), nombre: "ratón", ahora: t0).voz != nil)
        // Fotogramas cada 0,1 s durante 6 s: se vuelve a hablar solo una vez cada 3 s.
        var frases = 0
        for i in 1...60 {
            if a.alDetectarObjeto(raton(1.2 - Float(i) * 0.01), nombre: "ratón", ahora: t0 + Double(i) * 0.1).voz != nil {
                frases += 1
            }
        }
        #expect(frases == 1)
        #expect(a.guiandoAhora(t0 + 6))
    }

    @Test func masCercaVibraMasRapidoYDescentradoMasSuave() throws {
        var a = ArbitroDeSalida()
        let lejos = try #require(a.alDetectarObjeto(raton(1.5), nombre: "ratón", ahora: t0).haptica.intervalo)
        let cerca = a.alDetectarObjeto(raton(0.5), nombre: "ratón", ahora: t0 + 0.1).haptica
        #expect(try #require(cerca.intervalo) < lejos)
        let lateral = a.alDetectarObjeto(raton(0.5, x: 0.05), nombre: "ratón", ahora: t0 + 0.2).haptica
        #expect(lateral.intensidad < cerca.intensidad)
    }

    @Test func avisaUnaVezQueLoTienesDelante() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(0.5), nombre: "ratón", ahora: t0)
        let llega = a.alDetectarObjeto(raton(0.25), nombre: "ratón", ahora: t0 + 0.5)
        #expect(llega.voz == MensajeHablado("Lo tienes delante, a 30 centímetros. Extiende la mano.", urgente: true))
        #expect(a.alDetectarObjeto(raton(0.24), nombre: "ratón", ahora: t0 + 1).voz == nil)
        // Después recuerda la posición sin repetir la frase completa.
        #expect(a.alDetectarObjeto(raton(0.22), nombre: "ratón", ahora: t0 + 4).voz?.texto == "Delante, a 20 centímetros")
    }

    @Test func avisaSiLoPierdeYAlRecuperarlo() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(0.8), nombre: "ratón", ahora: t0)
        #expect(a.alDetectarObjeto(nil, nombre: "ratón", ahora: t0 + 1).voz == nil)  // parpadeo: se sigue guiando
        #expect(a.guiandoAhora(t0 + 1))
        let perdido = a.alDetectarObjeto(nil, nombre: "ratón", ahora: t0 + 3)
        #expect(perdido.voz?.texto == "Lo he perdido, mueve el móvil despacio")
        #expect(perdido.haptica == .silencio)
        #expect(a.alDetectarObjeto(nil, nombre: "ratón", ahora: t0 + 4).voz == nil)
        // Al volver a verlo se dice enseguida, aunque no hayan pasado 3 s desde la última frase.
        #expect(a.alDetectarObjeto(raton(0.8), nombre: "ratón", ahora: t0 + 4.5).voz?.urgente == true)
    }

    @Test func peligroRealInterrumpeElGuiado() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(0.5), nombre: "ratón", ahora: t0)
        let pared = EstadoObstaculo(distancia: 0.3, tipo: "pared", nivel: .peligro)
        let d = a.alCambiarObstaculo(de: EstadoObstaculo(), a: pared, ahora: t0 + 0.5)
        #expect(d.voz?.urgente == true)
        #expect(d.haptica.intervalo == PatronHaptico.intervaloMinimo)
        #expect(a.alDetectarObjeto(raton(0.5), nombre: "ratón", ahora: t0 + 4).voz == nil)
        let pegado = EstadoObstaculo(distancia: 0.08, nivel: .peligro, pegadoACamara: true)
        _ = a.alCambiarObstaculo(de: pared, a: pegado, ahora: t0 + 5)
        #expect(a.alDetectarObjeto(raton(0.5), nombre: "ratón", ahora: t0 + 9).voz == nil)
    }

    @Test func objetoLejanoNoActivaLaInspeccion() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(1.5), nombre: "ratón", ahora: t0)
        #expect(!a.enInspeccion(t0))
        let mesa = EstadoObstaculo(distancia: 0.3, tipo: "mesa", nivel: .peligro)
        #expect(a.alCambiarObstaculo(de: EstadoObstaculo(), a: mesa, ahora: t0 + 0.1).voz != nil)
    }

    @Test func reiniciarOlvidaElObjeto() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(0.5), nombre: "ratón", ahora: t0)
        a.reiniciarGuiado()
        #expect(!a.guiandoAhora(t0))
        #expect(a.haptica(t0) == .silencio)
    }
}

/// Ancla 3D con el objeto fuera de la imagen (D08).
private func ancla(_ distancia: Float, grados: Float, enEncuadre: Bool = false) -> PosicionRelativa {
    PosicionRelativa(distancia: distancia, azimut: grados * .pi / 180, elevacion: 0, proyeccion: nil,
                     enEncuadre: enEncuadre)
}

@Suite("Árbitro: guiado con el ancla 3D fuera del encuadre (RF-03, AD-08)")
struct ArbitroAnclaTests {
    @Test func alSalirDelEncuadreDiceHaciaDondeEsta() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(1.2), nombre: "ratón", ahora: t0)
        // Sale por la derecha 2 s después: se dice enseguida, sin esperar a los 3 s.
        let d = a.alDetectarObjeto(nil, ancla: ancla(1.2, grados: 40), nombre: "ratón", ahora: t0 + 2)
        #expect(d.voz == MensajeHablado("Ratón, a tu derecha, a 1,2 metros", urgente: true))
        #expect(a.guiandoAhora(t0 + 2) && a.guiandoConAncla(t0 + 2))
    }

    @Test func sigueVibrandoSegunElAncla() throws {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(1.5), nombre: "ratón", ahora: t0)
        let lado = a.alDetectarObjeto(nil, ancla: ancla(1.5, grados: -60), nombre: "ratón", ahora: t0 + 1).haptica
        #expect(lado.intervalo != nil && lado.intensidad < 1)
        // Al encararlo y acercarse: más fuerte y más rápido.
        let delante = a.alDetectarObjeto(nil, ancla: ancla(0.8, grados: 3), nombre: "ratón", ahora: t0 + 2).haptica
        #expect(delante.intensidad == 1.0)
        #expect(try #require(delante.intervalo) < (try #require(lado.intervalo)))
    }

    @Test func anunciaLosCambiosDeDireccionSinAtropellarse() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(1.0), nombre: "ratón", ahora: t0)
        #expect(a.alDetectarObjeto(nil, ancla: ancla(1, grados: 150), nombre: "ratón", ahora: t0 + 2).voz?.texto
                == "Ratón, detrás de ti, a 1,0 metros")
        // Cambia a la derecha medio segundo después: espera a que pasen 1,5 s desde la última frase.
        #expect(a.alDetectarObjeto(nil, ancla: ancla(1, grados: 80), nombre: "ratón", ahora: t0 + 2.5).voz == nil)
        #expect(a.alDetectarObjeto(nil, ancla: ancla(1, grados: 70), nombre: "ratón", ahora: t0 + 3.6).voz?.texto
                == "Ratón, a tu derecha, a 1,0 metros")
        // Sin cambio de dirección, una frase cada 3 s.
        var frases = 0
        for i in 1...60 where a.alDetectarObjeto(nil, ancla: ancla(1, grados: 70), nombre: "ratón",
                                                 ahora: t0 + 3.6 + Double(i) * 0.1).voz != nil { frases += 1 }
        #expect(frases == 1)
    }

    @Test func alCaducarElAnclaAvisaEnseguidaDeQueLoHaPerdido() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(1.0), nombre: "ratón", ahora: t0)
        _ = a.alDetectarObjeto(nil, ancla: ancla(1, grados: 50), nombre: "ratón", ahora: t0 + 1)
        let d = a.alDetectarObjeto(nil, ancla: nil, nombre: "ratón", ahora: t0 + 1.1)
        #expect(d.voz?.texto == "Lo he perdido, mueve el móvil despacio")
        #expect(d.haptica == .silencio)
        #expect(!a.guiandoAhora(t0 + 1.1))
    }

    @Test func alVolverAVerloLoDiceEnseguida() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(1.0), nombre: "ratón", ahora: t0)
        _ = a.alDetectarObjeto(nil, ancla: ancla(1, grados: 50), nombre: "ratón", ahora: t0 + 1)
        let d = a.alDetectarObjeto(raton(0.9), nombre: "ratón", ahora: t0 + 1.5)
        #expect(d.voz == MensajeHablado("Ratón, delante de ti, a 90 centímetros", urgente: true))
        #expect(!a.guiandoConAncla(t0 + 1.5))
    }

    /// El detector pierde el objeto en el último tramo (demasiado cerca o tapado por la mano): con el
    /// ancla a menos de 0,6 m se mantiene el modo inspección y la mesa sigue sin bloquear.
    @Test func elAnclaMantieneElModoInspeccion() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(0.5), nombre: "ratón", ahora: t0)
        _ = a.alDetectarObjeto(nil, ancla: ancla(0.35, grados: 5, enEncuadre: true), nombre: "ratón", ahora: t0 + 1)
        #expect(a.enInspeccion(t0 + 1))
        let mesa = EstadoObstaculo(distancia: 0.2, tipo: "mesa", nivel: .peligro)
        #expect(a.alCambiarObstaculo(de: EstadoObstaculo(), a: mesa, ahora: t0 + 1.1).voz == nil)
    }

    @Test func elPeligroRealCallaElGuiadoConAncla() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(1.5), nombre: "ratón", ahora: t0)
        let pared = EstadoObstaculo(distancia: 0.3, tipo: "pared", nivel: .peligro)
        _ = a.alCambiarObstaculo(de: EstadoObstaculo(), a: pared, ahora: t0 + 0.5)
        let d = a.alDetectarObjeto(nil, ancla: ancla(1.5, grados: 90), nombre: "ratón", ahora: t0 + 5)
        #expect(d.voz == nil)
        #expect(d.haptica.intervalo == PatronHaptico.intervaloMinimo)
    }
}
