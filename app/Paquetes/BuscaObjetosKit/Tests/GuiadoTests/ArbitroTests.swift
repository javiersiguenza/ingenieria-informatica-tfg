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
        #expect(d.voz == MensajeHablado("Cuidado, mesa a 20 centímetros", prioridad: .peligro))
        #expect(d.haptica.intervalo == PatronHaptico.intervaloMinimo)
        #expect(d.haptica.intensidad == 1.0)
        #expect(d.haptica.patron == .zumbido)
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
        // Al llegar se señala al instante con vibración y sonido; la frase espera a los 2 s (RF-05).
        let llega = a.alDetectarObjeto(raton(0.25), nombre: "ratón", ahora: t0 + 0.5)
        #expect(llega.hito == .encontrado)
        #expect(llega.voz == nil)
        let frase = a.alDetectarObjeto(raton(0.25), nombre: "ratón", ahora: t0 + 2)
        #expect(frase.voz == MensajeHablado("Lo tienes delante, a 30 centímetros. Extiende la mano.", prioridad: .novedad))
        #expect(frase.hito == nil)
        #expect(a.alDetectarObjeto(raton(0.24), nombre: "ratón", ahora: t0 + 4.5).voz == nil)
        // Después recuerda la posición sin repetir la frase completa.
        #expect(a.alDetectarObjeto(raton(0.22), nombre: "ratón", ahora: t0 + 5.1).voz
                == MensajeHablado("Delante, a 20 centímetros", prioridad: .rutina))
    }

    @Test func siSeAlejaYVuelveLoAnunciaOtraVez() {
        var a = ArbitroDeSalida()
        #expect(a.alDetectarObjeto(raton(0.25), nombre: "ratón", ahora: t0).hito == .encontrado)
        #expect(a.alDetectarObjeto(raton(0.35), nombre: "ratón", ahora: t0 + 1).hito == nil)  // dentro de la histéresis
        #expect(a.alDetectarObjeto(raton(0.25), nombre: "ratón", ahora: t0 + 2).hito == nil)
        _ = a.alDetectarObjeto(raton(0.6), nombre: "ratón", ahora: t0 + 3)
        #expect(a.alDetectarObjeto(raton(0.25), nombre: "ratón", ahora: t0 + 4).hito == .encontrado)
    }

    @Test func avisaSiLoPierdeYAlRecuperarlo() {
        var a = ArbitroDeSalida()
        #expect(a.alDetectarObjeto(raton(0.8), nombre: "ratón", ahora: t0).hito == .localizado)
        #expect(a.alDetectarObjeto(nil, nombre: "ratón", ahora: t0 + 1).voz == nil)  // parpadeo: se sigue guiando
        #expect(a.guiandoAhora(t0 + 1))
        let perdido = a.alDetectarObjeto(nil, nombre: "ratón", ahora: t0 + 3)
        #expect(perdido.voz == MensajeHablado("Lo he perdido, mueve el móvil despacio", prioridad: .novedad))
        #expect(perdido.hito == .perdido)
        #expect(perdido.haptica == .silencio)
        #expect(perdido.sonido == nil)
        let despues = a.alDetectarObjeto(nil, nombre: "ratón", ahora: t0 + 4)
        #expect(despues.voz == nil && despues.hito == nil)
        // Al volver a verlo se señala enseguida y se dice en cuanto pasan 2 s desde la última frase.
        let vuelve = a.alDetectarObjeto(raton(0.8), nombre: "ratón", ahora: t0 + 4.5)
        #expect(vuelve.hito == .localizado && vuelve.voz == nil)
        #expect(a.alDetectarObjeto(raton(0.8), nombre: "ratón", ahora: t0 + 5).voz?.prioridad == .novedad)
    }

    @Test func peligroRealInterrumpeElGuiado() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(0.5), nombre: "ratón", ahora: t0)
        let pared = EstadoObstaculo(distancia: 0.3, tipo: "pared", nivel: .peligro)
        let d = a.alCambiarObstaculo(de: EstadoObstaculo(), a: pared, ahora: t0 + 0.5)
        #expect(d.voz?.prioridad == .peligro)
        #expect(d.haptica.patron == .zumbido)
        #expect(d.sonido == nil)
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
        // Ya no se ve: se dice que es un recuerdo (2026-11-19).
        #expect(d.voz == MensajeHablado("No lo veo ahora. Lo vi a tu derecha, a 1,2 metros", prioridad: .novedad))
        #expect(a.guiandoAhora(t0 + 2) && a.guiandoConAncla(t0 + 2))
    }

    @Test func unParpadeoDelDetectorNoEsDejarDeVerlo() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(1.2), nombre: "ratón", ahora: t0)
        // 0,5 s sin detección (dentro del margen de 1 s): ninguna frase de «no lo veo».
        for i in 1...15 {
            let texto = a.alDetectarObjeto(nil, ancla: ancla(1.2, grados: 5, enEncuadre: true), nombre: "ratón",
                                           ahora: t0 + Double(i) / 30).voz?.texto ?? ""
            #expect(!texto.contains("No lo veo"))
        }
    }

    @Test func sigueVibrandoSegunElAncla() throws {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(1.5), nombre: "ratón", ahora: t0)
        let lado = a.alDetectarObjeto(nil, ancla: ancla(1.5, grados: -60), nombre: "ratón", ahora: t0 + 1).haptica
        #expect(lado.intervalo != nil && lado.intensidad < 1)
        // Al encararlo y acercarse: más fuerte y más rápido.
        let delante = a.alDetectarObjeto(nil, ancla: ancla(0.8, grados: 3), nombre: "ratón", ahora: t0 + 2).haptica
        #expect(delante.intensidad > 0.9)
        #expect(try #require(delante.intervalo) < (try #require(lado.intervalo)))
    }

    @Test func anunciaLosCambiosDeDireccionSinAtropellarse() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(1.0), nombre: "ratón", ahora: t0)
        #expect(a.alDetectarObjeto(nil, ancla: ancla(1, grados: 150), nombre: "ratón", ahora: t0 + 2).voz?.texto
                == "No lo veo ahora. Lo vi detrás de ti, a 1,0 metros")
        // Cambia a la derecha medio segundo después: espera a que pasen 2 s desde la última frase.
        #expect(a.alDetectarObjeto(nil, ancla: ancla(1, grados: 80), nombre: "ratón", ahora: t0 + 2.5).voz == nil)
        #expect(a.alDetectarObjeto(nil, ancla: ancla(1, grados: 70), nombre: "ratón", ahora: t0 + 3.6).voz == nil)
        #expect(a.alDetectarObjeto(nil, ancla: ancla(1, grados: 70), nombre: "ratón", ahora: t0 + 4.1).voz
                == MensajeHablado("No lo veo ahora. Lo vi a tu derecha, a 1,0 metros", prioridad: .novedad))
        // Sin cambio de dirección, una frase cada 3 s.
        var frases = 0
        for i in 1...60 where a.alDetectarObjeto(nil, ancla: ancla(1, grados: 70), nombre: "ratón",
                                                 ahora: t0 + 4.1 + Double(i) * 0.1).voz != nil { frases += 1 }
        #expect(frases == 1)
    }

    @Test func alCaducarElAnclaSenalaEnseguidaQueLoHaPerdido() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(1.0), nombre: "ratón", ahora: t0)
        _ = a.alDetectarObjeto(nil, ancla: ancla(1, grados: 50), nombre: "ratón", ahora: t0 + 1)
        let d = a.alDetectarObjeto(nil, ancla: nil, nombre: "ratón", ahora: t0 + 1.1)
        #expect(d.hito == .perdido)
        #expect(d.haptica == .silencio)
        #expect(!a.guiandoAhora(t0 + 1.1))
        // La frase llega cuando han pasado 2 s desde la anterior, y solo una vez.
        #expect(d.voz == nil)
        #expect(a.alDetectarObjeto(nil, ancla: nil, nombre: "ratón", ahora: t0 + 2).voz?.texto
                == "Lo he perdido, mueve el móvil despacio")
        #expect(a.alDetectarObjeto(nil, ancla: nil, nombre: "ratón", ahora: t0 + 5).voz == nil)
    }

    @Test func alVolverAVerloLoSenalaYLoDice() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(1.0), nombre: "ratón", ahora: t0)
        _ = a.alDetectarObjeto(nil, ancla: ancla(1, grados: 50), nombre: "ratón", ahora: t0 + 1)
        let d = a.alDetectarObjeto(raton(0.9), nombre: "ratón", ahora: t0 + 1.6)
        #expect(d.hito == .localizado)
        #expect(!a.guiandoConAncla(t0 + 1.6))
        #expect(a.alDetectarObjeto(raton(0.9), nombre: "ratón", ahora: t0 + 2.1).voz
                == MensajeHablado("Ratón, delante de ti, a 90 centímetros", prioridad: .novedad))
    }

    /// El detector deja de ver el objeto al acercar la mano: con el ancla delante y a menos de 0,3 m
    /// también se anuncia que está al alcance.
    @Test func conElAnclaTambienAnunciaQueEstaDelante() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(0.5), nombre: "ratón", ahora: t0)
        let d = a.alDetectarObjeto(nil, ancla: ancla(0.25, grados: 4, enEncuadre: true), nombre: "ratón", ahora: t0 + 2.5)
        #expect(d.hito == .encontrado)
        // Con el ancla no se afirma lo que no se ve.
        #expect(d.voz?.texto == "Debería estar delante, a 30 centímetros. Extiende la mano.")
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

/// Gafas sobre una mesa de 0,75 m de alto: su punto 3D queda 2 cm por encima del tablero.
private let gafasEnLaMesa = ApoyoDelObjeto(objeto: SIMD3<Float>(0, 0.77, -0.4), alturaDelPlano: 0.75)

@Suite("Árbitro: modo inspección con la geometría del apoyo (RF-18, D10)")
struct ArbitroInspeccionTests {
    @Test func seEntraAMenosDe60CentimetrosYSeSaleAMasDe75() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(0.7), nombre: "ratón", ahora: t0)
        #expect(!a.enInspeccion(t0))
        _ = a.alDetectarObjeto(raton(0.55), nombre: "ratón", ahora: t0 + 0.1)
        #expect(a.enInspeccion(t0 + 0.1))
        // El LiDAR oscila en el límite: el modo no parpadea.
        _ = a.alDetectarObjeto(raton(0.7), nombre: "ratón", ahora: t0 + 0.2)
        #expect(a.enInspeccion(t0 + 0.2))
        _ = a.alDetectarObjeto(raton(0.8), nombre: "ratón", ahora: t0 + 0.3)
        #expect(!a.enInspeccion(t0 + 0.3))
        _ = a.alDetectarObjeto(raton(0.7), nombre: "ratón", ahora: t0 + 0.4)
        #expect(!a.enInspeccion(t0 + 0.4))
        // Sin distancia no se puede afirmar que esté cerca.
        _ = a.alDetectarObjeto(raton(0.4), nombre: "ratón", ahora: t0 + 0.5)
        _ = a.alDetectarObjeto(raton(nil), nombre: "ratón", ahora: t0 + 0.6)
        #expect(!a.enInspeccion(t0 + 0.6))
        // Y sin detección reciente tampoco hay modo inspección.
        _ = a.alDetectarObjeto(raton(0.4), nombre: "ratón", ahora: t0 + 0.7)
        #expect(a.enInspeccion(t0 + 0.7) && !a.enInspeccion(t0 + 5))
    }

    /// Criterio de aceptación de RF-18: «gafas sobre la mesa» sin que el aviso de mesa bloquee la voz.
    @Test func laMesaDondeEstaElObjetoNoBloqueaElGuiado() {
        var a = ArbitroDeSalida()
        a.fijarApoyo(gafasEnLaMesa)
        _ = a.alDetectarObjeto(raton(0.45), nombre: "gafas", ahora: t0)
        // Borde de la mesa a 15 cm, sin clasificar, a la altura del tablero.
        let mesa = EstadoObstaculo(distancia: 0.15, nivel: .peligro, alturaCima: 0.76)
        #expect(a.esApoyoDelObjeto(mesa, ahora: t0 + 0.1))
        let d = a.alCambiarObstaculo(de: EstadoObstaculo(), a: mesa, ahora: t0 + 0.1)
        #expect(d.voz == nil && d.haptica.patron == .toque && d.sonido != nil)
        // El guiado sigue hablando (repetición a los 3 s de la primera frase).
        #expect(a.alDetectarObjeto(raton(0.45), nombre: "gafas", ahora: t0 + 3.5).voz?.texto
                == "Gafas, delante de ti, a 50 centímetros")
        // Una taza al lado, 10 cm más alta que las gafas, tampoco bloquea.
        let conTaza = EstadoObstaculo(distancia: 0.15, nivel: .peligro, alturaCima: 0.87)
        #expect(a.esApoyoDelObjeto(conTaza, ahora: t0 + 3.6))
    }

    /// Lo que la versión mínima dejaba pasar: algo sin clasificar que no es la mesa (una persona, un
    /// mueble alto, una puerta abierta) con el objeto a menos de 0,6 m.
    @Test func loQueSobresalePorEncimaDelObjetoSigueSiendoPeligro() {
        var a = ArbitroDeSalida()
        a.fijarApoyo(gafasEnLaMesa)
        _ = a.alDetectarObjeto(raton(0.45), nombre: "gafas", ahora: t0)
        let alto = EstadoObstaculo(distancia: 0.3, nivel: .peligro, alturaCima: 1.3)
        #expect(!a.esApoyoDelObjeto(alto, ahora: t0 + 0.1))
        let d = a.alCambiarObstaculo(de: EstadoObstaculo(), a: alto, ahora: t0 + 0.1)
        #expect(d.voz == MensajeHablado("Cuidado, obstáculo a 30 centímetros", prioridad: .peligro))
        #expect(d.haptica.patron == .zumbido && d.sonido == nil)
        // Al apartarse vuelve el guiado.
        let mesa = EstadoObstaculo(distancia: 0.15, nivel: .peligro, alturaCima: 0.75)
        #expect(a.alCambiarObstaculo(de: alto, a: mesa, ahora: t0 + 0.2).haptica.patron == .toque)
    }

    @Test func unaParedNuncaEsElApoyoAunqueSeaBaja() {
        var a = ArbitroDeSalida()
        a.fijarApoyo(gafasEnLaMesa)
        _ = a.alDetectarObjeto(raton(0.45), nombre: "gafas", ahora: t0)
        for tipo in ["pared", "puerta", "ventana"] {
            #expect(!a.esApoyoDelObjeto(EstadoObstaculo(distancia: 0.3, tipo: tipo, nivel: .peligro, alturaCima: 0.7),
                                        ahora: t0))
        }
        #expect(!a.esApoyoDelObjeto(EstadoObstaculo(distancia: 0.08, nivel: .peligro, pegadoACamara: true), ahora: t0))
    }

    /// Sin ancla 3D (ARKit sin seguimiento fiable) o sin altura del obstáculo decide la regla por tipo.
    @Test func sinGeometriaDecideSoloElTipo() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(0.45), nombre: "gafas", ahora: t0)
        #expect(a.esApoyoDelObjeto(EstadoObstaculo(distancia: 0.3, nivel: .peligro, alturaCima: 1.3), ahora: t0))
        a.fijarApoyo(gafasEnLaMesa)
        #expect(a.esApoyoDelObjeto(EstadoObstaculo(distancia: 0.3, tipo: "mesa", nivel: .peligro), ahora: t0))
    }

    @Test func enInspeccionLaPrecaucionSoloSeIntercalaSiSobresale() {
        var a = ArbitroDeSalida()
        a.fijarApoyo(gafasEnLaMesa)
        _ = a.alDetectarObjeto(raton(0.45), nombre: "gafas", ahora: t0)
        let mesa = EstadoObstaculo(distancia: 0.7, nivel: .precaucion, alturaCima: 0.75)
        #expect(a.alCambiarObstaculo(de: EstadoObstaculo(), a: mesa, ahora: t0 + 0.1).haptica.intercalado == nil)
        let armario = EstadoObstaculo(distancia: 0.7, nivel: .precaucion, alturaCima: 1.4)
        #expect(a.alCambiarObstaculo(de: mesa, a: armario, ahora: t0 + 0.2).haptica.intercalado == .zumbido)
    }

    @Test func otraBusquedaOlvidaElApoyo() {
        var a = ArbitroDeSalida()
        a.fijarApoyo(gafasEnLaMesa)
        _ = a.alDetectarObjeto(raton(0.45), nombre: "gafas", ahora: t0)
        a.reiniciarGuiado()
        #expect(!a.enInspeccion(t0))
        // Con el objeto nuevo y sin su ancla, el obstáculo alto vuelve a juzgarse solo por el tipo.
        _ = a.alDetectarObjeto(raton(0.45), nombre: "llaves", ahora: t0 + 1)
        #expect(a.esApoyoDelObjeto(EstadoObstaculo(distancia: 0.3, nivel: .peligro, alturaCima: 1.3), ahora: t0 + 1))
    }
}

/// Prueba en el iPhone del 2026-11-14: ratón detectado y una silla delante, entre él y el ratón.
@Suite("Árbitro: obstáculo en el camino hacia el objeto")
struct ArbitroObstaculoEnElCaminoTests {
    static let frase = "Cuidado, asiento a 40 centímetros en medio del camino. Ratón, justo detrás. Si puedes, apártalo o rodéalo."

    @Test func diceQueElObjetoEstaDetrasYQueHacer() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(1.2), nombre: "ratón", ahora: t0)
        let silla = EstadoObstaculo(distancia: 0.4, tipo: "asiento", nivel: .peligro)
        #expect(a.estaEnElCamino(silla, ahora: t0 + 0.1))
        let d = a.alCambiarObstaculo(de: EstadoObstaculo(), a: silla, ahora: t0 + 0.1)
        #expect(d.voz == MensajeHablado(Self.frase, prioridad: .peligro))
        #expect(d.haptica.patron == .zumbido)  // sigue siendo un peligro
    }

    @Test func noLoRepiteMientrasLaSillaSigaAhi() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(1.2), nombre: "ratón", ahora: t0)
        var anterior = EstadoObstaculo()
        var frases: [Double] = []
        // La distancia medida oscila y la clasificación parpadea durante 20 s.
        for i in 0..<200 {
            let t = Double(i) * 0.1
            if i % 10 == 0 { _ = a.alDetectarObjeto(raton(1.2), nombre: "ratón", ahora: t0 + t) }
            let nuevo = EstadoObstaculo(distancia: 0.38 + Float(i % 5) * 0.01, tipo: i % 7 == 0 ? nil : "asiento",
                                        nivel: .peligro)
            if a.alCambiarObstaculo(de: anterior, a: nuevo, ahora: t0 + t + 0.05).voz != nil { frases.append(t) }
            anterior = nuevo
        }
        #expect(frases.count == 3)  // al empezar y cada 8 s
        #expect(zip(frases, frases.dropFirst()).allSatisfy { $1 - $0 > 8 })
    }

    @Test func enPrecaucionSeDiceUnaVezSinCortarElGuiado() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(1.6), nombre: "ratón", ahora: t0)
        let lejos = EstadoObstaculo(distancia: 0.8, tipo: "asiento", nivel: .precaucion)
        let d = a.alCambiarObstaculo(de: EstadoObstaculo(), a: lejos, ahora: t0 + 0.1)
        #expect(d.voz?.prioridad == .novedad)
        #expect(d.voz?.texto.hasPrefix("Cuidado, asiento a 80 centímetros en medio del camino.") == true)
        #expect(d.haptica.patron == .toque && d.haptica.intercalado == .zumbido)
        // Al acercarse a peligro se vuelve a decir, ya como peligro.
        let cerca = EstadoObstaculo(distancia: 0.45, tipo: "asiento", nivel: .peligro)
        #expect(a.alCambiarObstaculo(de: lejos, a: cerca, ahora: t0 + 1).voz == nil)  // < 1,5 s
        #expect(a.alCambiarObstaculo(de: cerca, a: cerca.conDistancia(0.44), ahora: t0 + 2).voz?.prioridad == .peligro)
    }

    @Test func conOtroTipoCambiaElPronombre() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(1.2), nombre: "gafas negras", ahora: t0)
        let d = a.alCambiarObstaculo(de: EstadoObstaculo(), a: EstadoObstaculo(distancia: 0.4, tipo: "mesa", nivel: .peligro),
                                     ahora: t0 + 0.1)
        #expect(d.voz?.texto == "Cuidado, mesa a 40 centímetros en medio del camino. Gafas negras, justo detrás. Si puedes, apártala o rodéala.")
    }

    @Test func siNoEstaEnElCaminoEsElAvisoDeSiempre() {
        let silla = EstadoObstaculo(distancia: 0.4, tipo: "asiento", nivel: .peligro)
        // Objeto a un lado.
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(1.2, x: 0.7), nombre: "ratón", ahora: t0)
        #expect(a.alCambiarObstaculo(de: EstadoObstaculo(), a: silla, ahora: t0 + 0.1).voz?.texto
                == "Cuidado, asiento a 40 centímetros")
        // Objeto más cerca que el obstáculo (el obstáculo no tapa el camino).
        var b = ArbitroDeSalida()
        _ = b.alDetectarObjeto(raton(0.5), nombre: "ratón", ahora: t0)
        #expect(!b.estaEnElCamino(EstadoObstaculo(distancia: 0.4, tipo: "asiento", nivel: .peligro, alturaCima: 2), ahora: t0))
        // Una pared no se puede apartar; sin guiado tampoco hay objeto del que hablar.
        var c = ArbitroDeSalida()
        _ = c.alDetectarObjeto(raton(1.2), nombre: "ratón", ahora: t0)
        #expect(!c.estaEnElCamino(EstadoObstaculo(distancia: 0.4, tipo: "pared", nivel: .peligro), ahora: t0))
        #expect(!c.estaEnElCamino(silla, ahora: t0 + 5))
        #expect(!ArbitroDeSalida().estaEnElCamino(silla, ahora: t0))
    }
}

private extension EstadoObstaculo {
    func conDistancia(_ d: Float) -> EstadoObstaculo { var e = self; e.distancia = d; return e }
}

@Suite("Árbitro: patrones, sonido y ritmo de la voz (D09: RF-04, RF-05, RF-17)")
struct ArbitroMultimodalTests {
    @Test func cadaEstadoTieneSuPatronDeVibracion() {
        var a = ArbitroDeSalida()
        #expect(a.alCambiarObstaculo(de: EstadoObstaculo(), a: .desconocido("Levanta el móvil"), ahora: t0)
            .haptica.patron == .suave)
        let precaucion = a.alCambiarObstaculo(de: EstadoObstaculo(), a: EstadoObstaculo(distancia: 0.8, nivel: .precaucion),
                                              ahora: t0 + 1).haptica
        #expect(precaucion.patron == .zumbido && precaucion.intensidad < 1)
        let peligro = a.alCambiarObstaculo(de: EstadoObstaculo(), a: EstadoObstaculo(distancia: 0.3, tipo: "pared", nivel: .peligro),
                                           ahora: t0 + 2).haptica
        #expect(peligro.patron == .zumbido && peligro.intensidad == 1)
        _ = a.alCambiarObstaculo(de: EstadoObstaculo(), a: EstadoObstaculo(), ahora: t0 + 3)
        #expect(a.alDetectarObjeto(raton(1), nombre: "ratón", ahora: t0 + 4).haptica.patron == .toque)
    }

    @Test func laIntensidadCreceConElCentrado() {
        var a = ArbitroDeSalida()
        // De x = 0 (caja en el borde izquierdo) al centro: cada paso vibra igual o más fuerte.
        let intensidades = stride(from: 0.0, through: 0.4, by: 0.05).map {
            a.alDetectarObjeto(raton(1, x: $0), nombre: "ratón", ahora: t0).haptica.intensidad
        }
        #expect(intensidades == intensidades.sorted())
        #expect(intensidades.first! < 0.6 && intensidades.last! == 1)
    }

    @Test func laPrecaucionSeIntercalaSinCortarElGuiado() {
        var a = ArbitroDeSalida()
        // Ratón a un lado: la silla no está en el camino hacia él (si lo estuviera, se diría).
        _ = a.alDetectarObjeto(raton(1.5, x: 0.7), nombre: "ratón", ahora: t0)
        let silla = EstadoObstaculo(distancia: 0.8, tipo: "asiento", nivel: .precaucion)
        let d = a.alCambiarObstaculo(de: EstadoObstaculo(), a: silla, ahora: t0 + 0.1)
        #expect(d.haptica.patron == .toque && d.haptica.intercalado == .zumbido)
        #expect(d.voz == nil)  // mientras se guía, la precaución no se dice
        #expect(d.sonido != nil)
        // En modo inspección la superficie cercana es donde se apoya el objeto: no se intercala.
        #expect(a.alDetectarObjeto(raton(0.4), nombre: "ratón", ahora: t0 + 0.2).haptica.intercalado == nil)
    }

    @Test func caminandoHaciaElAnclaSinMedidaFiableSeIntercalaElPulsoSordo() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(1.5), nombre: "ratón", ahora: t0)
        _ = a.alCambiarObstaculo(de: EstadoObstaculo(), a: .desconocido("Levanta el móvil"), ahora: t0 + 0.1)
        // Viendo el objeto (se apunta hacia él) no hace falta; con el ancla se camina sin verlo.
        #expect(a.alDetectarObjeto(raton(1.5), nombre: "ratón", ahora: t0 + 0.2).haptica.intercalado == nil)
        #expect(a.alDetectarObjeto(nil, ancla: ancla(1.5, grados: 60), nombre: "ratón", ahora: t0 + 0.3)
            .haptica.intercalado == .suave)
    }

    @Test func elSonidoIndicaElLadoYElCentrado() throws {
        var a = ArbitroDeSalida()
        let izquierda = try #require(a.alDetectarObjeto(raton(1, x: 0.05), nombre: "ratón", ahora: t0).sonido)
        let centro = try #require(a.alDetectarObjeto(raton(1, x: 0.4), nombre: "ratón", ahora: t0).sonido)
        let derecha = try #require(a.alDetectarObjeto(raton(1, x: 0.75), nombre: "ratón", ahora: t0).sonido)
        #expect(izquierda.paneo < -0.5 && centro.paneo == 0 && derecha.paneo > 0.5)
        #expect(centro.frecuencia == PatronSonoro.frecuenciaCentrada)
        #expect(izquierda.frecuencia < centro.frecuencia && derecha.frecuencia < centro.frecuencia)
        // Fuera de la imagen suena por un solo lado; detrás, además, más grave.
        let fuera = try #require(a.alDetectarObjeto(nil, ancla: ancla(1, grados: -70), nombre: "ratón", ahora: t0).sonido)
        #expect(fuera == SalidaSonora(frecuencia: PatronSonoro.frecuenciaLateral, paneo: -1))
        let detras = try #require(a.alDetectarObjeto(nil, ancla: ancla(1, grados: 160), nombre: "ratón", ahora: t0).sonido)
        #expect(detras == SalidaSonora(frecuencia: PatronSonoro.frecuenciaDetras, paneo: 1))
    }

    @Test func sinGuiadoConPeligroODesactivadoNoHaySonido() {
        var a = ArbitroDeSalida()
        #expect(a.alDetectarObjeto(nil, nombre: "ratón", ahora: t0).sonido == nil)
        _ = a.alDetectarObjeto(raton(1), nombre: "ratón", ahora: t0)
        let pared = EstadoObstaculo(distancia: 0.3, tipo: "pared", nivel: .peligro)
        #expect(a.alCambiarObstaculo(de: EstadoObstaculo(), a: pared, ahora: t0 + 0.1).sonido == nil)
        let conPeligro = a.alDetectarObjeto(raton(1), nombre: "ratón", ahora: t0 + 0.2)
        #expect(conPeligro.sonido == nil && conPeligro.hito == nil)
        #expect(a.alCambiarObstaculo(de: pared, a: EstadoObstaculo(), ahora: t0 + 0.3).sonido != nil)
        a.sonidoActivo = false
        #expect(a.alDetectarObjeto(raton(1), nombre: "ratón", ahora: t0 + 0.4).sonido == nil)
    }

    @Test func elParpadeoDelDetectorNoRepiteLaSenalDeLocalizado() {
        var a = ArbitroDeSalida()
        var senales = 0
        // 3 s alternando detección y ancla cada fotograma (0,05 s).
        for i in 0..<60 {
            let ahora = t0 + Double(i) * 0.05
            let d = i % 2 == 0 ? a.alDetectarObjeto(raton(1), nombre: "ratón", ahora: ahora)
                               : a.alDetectarObjeto(nil, ancla: ancla(1, grados: 2), nombre: "ratón", ahora: ahora)
            if d.hito == .localizado { senales += 1 }
        }
        #expect(senales == 2)  // una cada 1,5 s como mucho
    }

    @Test func laPrimeraFraseRespetaElBuscando() {
        var a = ArbitroDeSalida()
        a.reiniciarGuiado(ahora: t0)  // se acaba de decir «Buscando ratón»
        let visto = a.alDetectarObjeto(raton(1), nombre: "ratón", ahora: t0 + 0.3)
        #expect(visto.hito == .localizado && visto.voz == nil && visto.haptica.intervalo != nil)
        #expect(a.alDetectarObjeto(raton(1), nombre: "ratón", ahora: t0 + 2).voz?.texto
                == "Ratón, delante de ti, a 1,0 metros")
    }

    /// Criterio de aceptación de RF-05: como máximo una frase de guiado cada 2 s, pase lo que pase.
    @Test func nuncaHayDosFrasesDeGuiadoEnMenosDeDosSegundos() {
        var a = ArbitroDeSalida()
        var generador = SystemRandomNumberGenerator()
        var momentos: [Double] = []
        // 60 s a 20 fotogramas por segundo con el objeto saltando de sitio, perdiéndose y volviendo.
        for i in 0..<1200 {
            let t = Double(i) * 0.05
            let d: DecisionDeSalida
            switch Int.random(in: 0..<10, using: &generador) {
            case 0...4:
                d = a.alDetectarObjeto(raton(Float.random(in: 0.15...2, using: &generador),
                                             x: Double.random(in: 0...0.8, using: &generador)),
                                       nombre: "ratón", ahora: t0 + t)
            case 5...7:
                d = a.alDetectarObjeto(nil, ancla: ancla(Float.random(in: 0.2...2, using: &generador),
                                                         grados: Float.random(in: -180...180, using: &generador)),
                                       nombre: "ratón", ahora: t0 + t)
            default:
                d = a.alDetectarObjeto(nil, nombre: "ratón", ahora: t0 + t)
            }
            if d.voz != nil { momentos.append(t) }
        }
        #expect(momentos.count > 10)
        #expect(zip(momentos, momentos.dropFirst()).allSatisfy { $1 - $0 >= 2 - 1e-9 })
    }
}

@Suite("Política de voz (RF-05)")
struct PoliticaDeVozTests {
    @Test func enSilencioSeDiceTodo() {
        for p in [PrioridadDeVoz.rutina, .novedad, .peligro] {
            #expect(PoliticaDeVoz.accion(para: p, enCurso: nil) == .decir)
        }
    }

    @Test func elPeligroInterrumpeATodoYNadaLoInterrumpe() {
        #expect(PoliticaDeVoz.accion(para: .peligro, enCurso: .rutina) == .interrumpirYDecir)
        #expect(PoliticaDeVoz.accion(para: .peligro, enCurso: .novedad) == .interrumpirYDecir)
        #expect(PoliticaDeVoz.accion(para: .peligro, enCurso: .peligro) == .interrumpirYDecir)
        #expect(PoliticaDeVoz.accion(para: .novedad, enCurso: .peligro) == .descartar)
        #expect(PoliticaDeVoz.accion(para: .rutina, enCurso: .peligro) == .descartar)
    }

    @Test func laNovedadSustituyeYLaRutinaEspera() {
        #expect(PoliticaDeVoz.accion(para: .novedad, enCurso: .rutina) == .interrumpirYDecir)
        #expect(PoliticaDeVoz.accion(para: .novedad, enCurso: .novedad) == .interrumpirYDecir)
        #expect(PoliticaDeVoz.accion(para: .rutina, enCurso: .rutina) == .descartar)
        #expect(PoliticaDeVoz.accion(para: .rutina, enCurso: .novedad) == .descartar)
    }

    @Test func conElMicrofonoAbiertoNoSeHabla() {
        #expect(PoliticaDeVoz.accion(para: .peligro, enCurso: nil, enPausa: true) == .descartar)
    }
}

@Suite("Árbitro: guiado en pausa mientras se pregunta «¿Lo tienes?» (D15)")
struct ArbitroPausaTests {
    @Test func enPausaNoGuiaPeroAvisaDelPeligro() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(0.25), nombre: "ratón", ahora: t0)
        a.guiadoEnPausa = true
        let d = a.alDetectarObjeto(raton(0.25), nombre: "ratón", ahora: t0 + 3)
        #expect(d.haptica == .silencio)
        #expect(d.sonido == nil)
        #expect(d.voz == nil && d.hito == nil)
        #expect(a.guiandoAhora(t0 + 3))  // sigue sabiendo dónde está
        let peligro = a.alCambiarObstaculo(de: EstadoObstaculo(),
                                           a: EstadoObstaculo(distancia: 0.3, tipo: "pared", nivel: .peligro), ahora: t0 + 4)
        #expect(peligro.haptica.patron == .zumbido)
        #expect(peligro.voz?.prioridad == .peligro)
    }

    @Test func alReanudarVuelveElGuiadoYNuevaBusquedaQuitaLaPausa() {
        var a = ArbitroDeSalida()
        _ = a.alDetectarObjeto(raton(0.5), nombre: "ratón", ahora: t0)
        a.guiadoEnPausa = true
        #expect(a.haptica(t0 + 0.5) == .silencio)
        a.guiadoEnPausa = false
        #expect(a.alDetectarObjeto(raton(0.5), nombre: "ratón", ahora: t0 + 1).haptica.patron == .toque)
        a.guiadoEnPausa = true
        a.reiniciarGuiado(ahora: t0 + 2)
        #expect(!a.guiadoEnPausa)
    }
}
