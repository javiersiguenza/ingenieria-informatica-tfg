// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Pruebas de la interacción sin vista (D18): qué hace cada gesto en cada momento y qué se dice.

import Testing
@testable import Nucleo

@Suite("Interacción sin vista")
struct InteraccionSinVistaTests {
    let reposo = ContextoDeInteraccion(rutaLentaDisponible: true)
    let buscando = ContextoDeInteraccion(hayBusqueda: true, rutaLentaDisponible: true)

    @Test func ningunGestoSeQuedaSinRespuesta() {
        // Fuera de la escucha, todo gesto hace algo o explica por qué no: nunca silencio.
        for contexto in [reposo, buscando, ContextoDeInteraccion(), ContextoDeInteraccion(hayBusqueda: true, preguntaPendiente: true)] {
            for gesto in GestoSinVista.allCases {
                #expect(InteraccionSinVista.accion(para: gesto, en: contexto) != .ignorar, "\(gesto) en \(contexto)")
            }
        }
    }

    @Test func dobleToqueYMagicTapHacenLoMismo() {
        for contexto in [reposo, buscando, ContextoDeInteraccion(hayBusqueda: true, preguntaPendiente: true),
                         ContextoDeInteraccion(escuchando: true)] {
            #expect(InteraccionSinVista.accion(para: .dobleToque, en: contexto)
                == InteraccionSinVista.accion(para: .magicTap, en: contexto))
        }
        #expect(InteraccionSinVista.accion(para: .dobleToque, en: reposo) == .hablar)
        #expect(InteraccionSinVista.accion(para: .dobleToque, en: buscando) == .hablar)
        // Tras «¿Lo tienes?» también habla: se responde de palabra (prueba del 2026-11-19, en la que
        // un doble toque para decir «no es esto» confirmaba la búsqueda).
        #expect(InteraccionSinVista.accion(para: .dobleToque, en: ContextoDeInteraccion(hayBusqueda: true, preguntaPendiente: true)) == .hablar)
    }

    @Test func soloSeConfirmaConUnaBusquedaEnMarcha() {
        #expect(InteraccionSinVista.accion(para: .mantener, en: buscando) == .confirmar)
        #expect(InteraccionSinVista.accion(para: .mantener, en: reposo) == .explicar(InteraccionSinVista.sinBusqueda))
        // Tras «¿Lo tienes?» se confirma manteniendo pulsado (o de palabra); el doble toque habla.
        let pregunta = ContextoDeInteraccion(hayBusqueda: true, preguntaPendiente: true)
        #expect(InteraccionSinVista.accion(para: .dobleToque, en: pregunta) == .hablar)
        #expect(InteraccionSinVista.accion(para: .mantener, en: pregunta) == .confirmar)
    }

    @Test func cancelarYComprobarNecesitanBusqueda() {
        #expect(InteraccionSinVista.accion(para: .deslizarAbajo, en: buscando) == .cancelar)
        #expect(InteraccionSinVista.accion(para: .deslizarAbajo, en: reposo) == .explicar(InteraccionSinVista.sinBusqueda))
        #expect(InteraccionSinVista.accion(para: .deslizarArriba, en: buscando) == .verificar)
        if case .explicar = InteraccionSinVista.accion(para: .deslizarArriba, en: reposo) {} else {
            Issue.record("sin búsqueda, «¿es esto?» debe explicarse")
        }
        // Describir no necesita búsqueda.
        #expect(InteraccionSinVista.accion(para: .deslizarIzquierda, en: reposo) == .describir)
    }

    @Test func rutaLentaNoInstaladaOcupada() {
        let sinRuta = ContextoDeInteraccion(hayBusqueda: true)
        #expect(InteraccionSinVista.accion(para: .deslizarArriba, en: sinRuta) == .explicar(InteraccionSinVista.rutaLentaNoInstalada))
        #expect(InteraccionSinVista.accion(para: .deslizarIzquierda, en: sinRuta) == .explicar(InteraccionSinVista.rutaLentaNoInstalada))
        let ocupada = ContextoDeInteraccion(hayBusqueda: true, rutaLentaDisponible: true, rutaLentaOcupada: true)
        #expect(InteraccionSinVista.accion(para: .deslizarArriba, en: ocupada) == .explicar(InteraccionSinVista.esperaRutaLenta))
        #expect(InteraccionSinVista.accion(para: .deslizarIzquierda, en: ocupada) == .explicar(InteraccionSinVista.esperaRutaLenta))
    }

    @Test func mientrasEscuchaSoloSeCortaLaEscucha() {
        let escuchando = ContextoDeInteraccion(hayBusqueda: true, escuchando: true, rutaLentaDisponible: true)
        for gesto in GestoSinVista.allCases {
            let accion = InteraccionSinVista.accion(para: gesto, en: escuchando)
            if [.toque, .dobleToque, .magicTap].contains(gesto) {
                #expect(accion == .dejarDeEscuchar)
            } else {
                #expect(accion == .ignorar, "\(gesto) no debe cancelar ni confirmar con el micrófono abierto")
            }
        }
    }

    @Test func laAyudaNombraCadaGesto() {
        let ayuda = InteraccionSinVista.ayuda(rutaLentaDisponible: true)
        for texto in ["dos veces", "Un toque", "Mantén pulsado", "abajo", "arriba", "izquierda", "derecha", "ajustes"] {
            #expect(ayuda.contains(texto), "falta «\(texto)»")
        }
        #expect(!InteraccionSinVista.ayuda(rutaLentaDisponible: false).contains("arriba"))
    }

    @Test func conVoiceOverLaAyudaUsaLosGestosDeVoiceOver() {
        let ayuda = InteraccionSinVista.ayuda(rutaLentaDisponible: true, voiceOver: true)
        for texto in ["toca dos veces", "Magic Tap", "rotor", "Lo tengo", "Cancelar", "Es esto", "Qué hay delante", "ajustes"] {
            #expect(ayuda.contains(texto), "falta «\(texto)»")
        }
        // Con VoiceOver no se enseñan gestos que VoiceOver captura.
        #expect(!ayuda.contains("Desliza a la derecha"))
        #expect(!ayuda.contains("Mantén pulsado"))
        #expect(!InteraccionSinVista.ayuda(rutaLentaDisponible: false, voiceOver: true).contains("Es esto"))
    }

    @Test func fraseDeEstadoSegunElMomento() {
        let libre = EstadoObstaculo()
        #expect(InteraccionSinVista.fraseDeEstado(estado: .reposo, nombre: nil, distancia: nil, direccion: nil, obstaculo: libre)
            == InteraccionSinVista.sinBusqueda)
        #expect(InteraccionSinVista.fraseDeEstado(estado: .buscando, nombre: "gafas", distancia: nil, direccion: nil, obstaculo: libre)
            .hasPrefix("Buscando gafas"))
        #expect(InteraccionSinVista.fraseDeEstado(estado: .guiando, nombre: "gafas", distancia: 1.24, direccion: .derecha, obstaculo: libre)
            == "Gafas a 1,2 metros, a tu derecha.")
        #expect(InteraccionSinVista.fraseDeEstado(estado: .fueraDeEncuadre, nombre: "ratón", distancia: 2, direccion: .detras, obstaculo: libre)
            == "Ratón a 2,0 metros, detrás de ti. Gira el móvil hacia ese lado.")
        #expect(InteraccionSinVista.fraseDeEstado(estado: .inspeccion, nombre: "llaves", distancia: 0.4, direccion: .delante, obstaculo: libre)
            .contains("muy cerca a 40 centímetros"))
        #expect(InteraccionSinVista.fraseDeEstado(estado: .encontrado, nombre: "gafas", distancia: 0.2, direccion: nil, obstaculo: libre)
            .hasPrefix("¿Tienes gafas?"))
    }

    @Test func elPeligroVaPrimero() {
        let peligro = EstadoObstaculo(distancia: 0.4, tipo: "mesa", nivel: .peligro)
        let frase = InteraccionSinVista.fraseDeEstado(estado: .guiando, nombre: "gafas", distancia: 1, direccion: .delante,
                                                      obstaculo: peligro)
        #expect(frase.hasPrefix("Cuidado, mesa a 40 centímetros."))
        #expect(frase.contains("Gafas a 1,0 metros"))
        let sinTipo = EstadoObstaculo(nivel: .precaucion)
        #expect(InteraccionSinVista.fraseDeEstado(estado: .reposo, nombre: nil, distancia: nil, direccion: nil, obstaculo: sinTipo)
            .hasPrefix("Atención, obstáculo."))
    }

    @Test func escalaDeLaVibracionNuncaLaApaga() {
        #expect(PatronHaptico.escala(0) == 0.3)
        #expect(PatronHaptico.escala(1) == 1)
        #expect(PatronHaptico.escala(-5) == 0.3)
        #expect(PatronHaptico.escala(7) == 1)
    }

    @Test func noEsEstoSoloConBusqueda() {
        #expect(InteraccionSinVista.accion(para: .noEsEsto, en: buscando) == .rechazar)
        #expect(InteraccionSinVista.accion(para: .noEsEsto, en: reposo) == .explicar(InteraccionSinVista.sinBusqueda))
        // Recién terminada como encontrada, «no es esto» la retoma.
        #expect(InteraccionSinVista.accion(para: .noEsEsto, en: ContextoDeInteraccion(puedeRetomar: true)) == .rechazar)
        #expect(InteraccionSinVista.ayuda(rutaLentaDisponible: true, voiceOver: true).contains("No es esto"))
        #expect(InteraccionSinVista.ayuda(rutaLentaDisponible: true).contains("no es esto"))
    }

    @Test func sitiosDescartados() {
        var s = SitiosDescartados()
        #expect(!s.contiene(SIMD3(0, 0, 0)))
        s.anadir(SIMD3(0.2, 0.8, -0.5))
        #expect(s.contiene(SIMD3(0.25, 0.8, -0.45)))   // a 7 cm
        #expect(!s.contiene(SIMD3(0.2, 0.8, -0.3)))    // a 20 cm
        s.vaciar()
        #expect(s.vacio)
    }

    @Test func fraseTrasUnRechazo() {
        let primera = FinDeBusqueda.fraseRechazo(nombre: "ratón", primero: true, conAtributos: false)
        #expect(primera.hasPrefix("Vale, ese no era. Sigo buscando ratón."))
        // Pide lo que se sabe por el tacto; el color solo «si lo sabes».
        for texto in ["tamaño", "material", "forma", "color si lo sabes"] { #expect(primera.contains(texto)) }
        #expect(FinDeBusqueda.fraseRechazo(nombre: "ratón", primero: false, conAtributos: false) == "Vale, ese no era. Sigo buscando ratón.")
        #expect(FinDeBusqueda.fraseRechazo(nombre: "ratón negro", primero: true, conAtributos: true) == "Vale, ese no era. Sigo buscando ratón negro.")
    }

    @Test func fraseDeEstadoConLoQueSeRecuerda() {
        let f = InteraccionSinVista.fraseDeEstado(estado: .fueraDeEncuadre, nombre: "ratón", distancia: 0.4,
                                                  direccion: .derecha, obstaculo: EstadoObstaculo(), vistoHace: 4.2)
        #expect(f == "No veo ratón ahora. Lo vi hace 4 segundos a tu derecha, a 40 centímetros. Gira el móvil hacia allí despacio.")
        let reciente = InteraccionSinVista.fraseDeEstado(estado: .guiando, nombre: "ratón", distancia: nil,
                                                         direccion: .izquierda, obstaculo: EstadoObstaculo(), vistoHace: 1.2)
        #expect(reciente.contains("hace un momento a tu izquierda"))
    }
}

