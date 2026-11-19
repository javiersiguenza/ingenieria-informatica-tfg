// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Pruebas del vigilante del fin de la búsqueda (D15): cuándo se pregunta «¿Lo tienes?», cuándo no
// (las falsas alarmas son el riesgo principal) y cuándo se vuelve a guiar.

import Testing
import simd
@testable import Nucleo

/// Fotogramas del detector a 10 Hz.
private let paso = 0.1

private func visto(_ distancia: Float, punto: SIMD3<Float>? = nil, inspeccion: Bool = true) -> ObservacionDeFin {
    ObservacionDeFin(visto: true, distancia: distancia, enInspeccion: inspeccion, punto: punto, anclaEnEncuadre: true)
}

/// Sin detección; el ancla está en la imagen a `ancla` m y el LiDAR mide `medida` m en ese píxel.
private func oculto(ancla: Float = 0.3, medida: Float?, enEncuadre: Bool = true) -> ObservacionDeFin {
    ObservacionDeFin(visto: false, distancia: ancla, enInspeccion: true, anclaEnEncuadre: enEncuadre,
                     profundidadDelAncla: ancla, profundidadMedida: medida)
}

/// Pasa la misma observación durante `segundos` y devuelve las decisiones distintas de `.nada`.
private func durante(_ v: inout VigilanteDeFin, _ o: ObservacionDeFin, desde t: inout Double, segundos: Double) -> [DecisionDeFin] {
    var decisiones: [DecisionDeFin] = []
    let fin = t + segundos
    while t < fin - 1e-9 {
        let d = v.observar(o, ahora: t)
        if d != .nada { decisiones.append(d) }
        t += paso
    }
    return decisiones
}

@Suite("Fin de la búsqueda: pregunta automática (D15)")
struct VigilanteDeFinTests {
    @Test func laManoDelanteDelObjetoAlAlcancePregunta() {
        var v = VigilanteDeFin(), t = 0.0
        #expect(durante(&v, visto(0.28), desde: &t, segundos: 1).isEmpty)
        // La mano tapa el objeto: el LiDAR mide 12 cm más cerca que el ancla.
        let d = durante(&v, oculto(medida: 0.18), desde: &t, segundos: 1)
        #expect(d == [.preguntar(.oclusion)])
        #expect(v.preguntando)
        #expect(v.preguntas[.oclusion] == 1)
    }

    @Test func unParpadeoDelDetectorNoPregunta() {
        var v = VigilanteDeFin(), t = 0.0
        _ = durante(&v, visto(0.28), desde: &t, segundos: 1)
        // 0,4 s sin verlo (menos que tiempoOculto) y vuelve a verse.
        #expect(durante(&v, oculto(medida: 0.18), desde: &t, segundos: 0.4).isEmpty)
        #expect(durante(&v, visto(0.28), desde: &t, segundos: 1).isEmpty)
        #expect(!v.preguntando)
    }

    @Test func dejarDeVerloSinNadaDelanteNoPregunta() {
        var v = VigilanteDeFin(), t = 0.0
        _ = durante(&v, visto(0.28), desde: &t, segundos: 1)
        // El LiDAR mide lo mismo que el ancla (el objeto sigue ahí, el detector falla) o sin medida.
        #expect(durante(&v, oculto(medida: 0.29), desde: &t, segundos: 2).isEmpty)
        #expect(durante(&v, oculto(medida: nil), desde: &t, segundos: 2).isEmpty)
    }

    @Test func siElMovilSeApartaDelObjetoNoPregunta() {
        var v = VigilanteDeFin(), t = 0.0
        _ = durante(&v, visto(0.28), desde: &t, segundos: 1)
        #expect(durante(&v, oculto(medida: 0.1, enEncuadre: false), desde: &t, segundos: 2).isEmpty)
    }

    @Test func taparloLejosDelAlcanceNoPregunta() {
        var v = VigilanteDeFin(), t = 0.0
        // Visto a 0,5 m (en inspección, pero no al alcance de la mano) y alguien pasa por delante.
        _ = durante(&v, visto(0.5), desde: &t, segundos: 1)
        #expect(durante(&v, oculto(ancla: 0.5, medida: 0.3), desde: &t, segundos: 2).isEmpty)
    }

    @Test func laOclusionTieneQueSeguirAVerloAlAlcance() {
        var v = VigilanteDeFin(), t = 0.0
        _ = durante(&v, visto(0.28), desde: &t, segundos: 1)
        // Pasan 3 s sin verlo y sin nada delante; después algo se cruza: ya no cuenta.
        _ = durante(&v, oculto(medida: 0.3), desde: &t, segundos: 3)
        #expect(durante(&v, oculto(medida: 0.15), desde: &t, segundos: 1).isEmpty)
    }

    @Test func elObjetoMovidoEnInspeccionPregunta() {
        var v = VigilanteDeFin(), t = 0.0
        let sitio = SIMD3<Float>(0, 0.8, -0.4)
        #expect(durante(&v, visto(0.4, punto: sitio), desde: &t, segundos: 1).isEmpty)
        // Lo levantan 15 cm.
        let d = durante(&v, visto(0.35, punto: sitio + SIMD3(0, 0.15, 0)), desde: &t, segundos: 1)
        #expect(d == [.preguntar(.desplazado)])
    }

    @Test func unSaltoGrandeNoEsUnObjetoMovido() {
        // Caso del vídeo (2026-11-19): la referencia quedó sobre un falso positivo (micrófono) y
        // después se ve el ratón real a 50 cm de allí: no se pregunta «¿Lo tienes?».
        var v = VigilanteDeFin(), t = 0.0
        let microfono = SIMD3<Float>(0.1, 0.9, -0.4)
        #expect(durante(&v, visto(0.4, punto: microfono), desde: &t, segundos: 1).isEmpty)
        let raton = microfono + SIMD3(0.3, -0.25, 0.3)
        #expect(durante(&v, visto(0.45, punto: raton), desde: &t, segundos: 2).isEmpty)
        // La nueva posición es la referencia: si después lo levantan 15 cm, sí pregunta.
        let d = durante(&v, visto(0.4, punto: raton + SIMD3(0, 0.15, 0)), desde: &t, segundos: 1)
        #expect(d == [.preguntar(.desplazado)])
    }

    @Test func elRuidoDelLidarNoEsUnDesplazamiento() {
        var v = VigilanteDeFin(), t = 0.0
        let sitio = SIMD3<Float>(0, 0.8, -0.4)
        var decisiones: [DecisionDeFin] = []
        for i in 0..<100 {
            // ±4 cm de ruido y una medida suelta a 20 cm cada 10 fotogramas.
            let ruido = SIMD3<Float>(Float(i % 3) * 0.02 - 0.02, Float(i % 5) * 0.01 - 0.02, 0)
            let salto: SIMD3<Float> = i % 10 == 9 ? SIMD3(0.2, 0, 0) : .zero
            let d = v.observar(visto(0.4, punto: sitio + ruido + salto), ahora: Double(i) * paso)
            if d != .nada { decisiones.append(d) }
        }
        #expect(decisiones.isEmpty)
    }

    @Test func fueraDeInspeccionNoSeMideElDesplazamiento() {
        var v = VigilanteDeFin(), t = 0.0
        _ = durante(&v, visto(1.2, punto: SIMD3(0, 0.8, -1.2), inspeccion: false), desde: &t, segundos: 1)
        #expect(durante(&v, visto(1.2, punto: SIMD3(0.5, 0.8, -1.2), inspeccion: false), desde: &t, segundos: 1).isEmpty)
    }

    @Test func sinRespuestaSeReanudaAlVolverAVerloTrasElPlazo() {
        var v = VigilanteDeFin(), t = 0.0
        _ = durante(&v, visto(0.28), desde: &t, segundos: 1)
        _ = durante(&v, oculto(medida: 0.18), desde: &t, segundos: 1)
        #expect(v.preguntando)
        // Antes del plazo de respuesta se sigue esperando aunque se vea.
        #expect(durante(&v, visto(0.28), desde: &t, segundos: 3).isEmpty)
        let d = durante(&v, visto(0.28), desde: &t, segundos: 3)
        #expect(d == [.reanudar])
        #expect(!v.preguntando)
    }

    @Test func sinRespuestaNiObjetoSeReanudaAlCaboDeLaEsperaMaxima() {
        var v = VigilanteDeFin(), t = 0.0
        _ = durante(&v, visto(0.28), desde: &t, segundos: 1)
        _ = durante(&v, oculto(medida: 0.18), desde: &t, segundos: 1)
        let d = durante(&v, oculto(medida: 0.18), desde: &t, segundos: 16)
        #expect(d == [.reanudar])
    }

    @Test func trasReanudarNoVuelveAPreguntarEnSeguida() {
        var v = VigilanteDeFin(), t = 0.0
        _ = durante(&v, visto(0.28), desde: &t, segundos: 1)
        _ = durante(&v, oculto(medida: 0.18), desde: &t, segundos: 1)
        v.negar(ahora: t)
        #expect(!v.preguntando)
        // Mismo gesto dentro de la pausa: no pregunta.
        _ = durante(&v, visto(0.28), desde: &t, segundos: 1)
        #expect(durante(&v, oculto(medida: 0.18), desde: &t, segundos: 1).isEmpty)
        // Pasada la pausa, sí.
        _ = durante(&v, visto(0.28), desde: &t, segundos: 9)
        #expect(durante(&v, oculto(medida: 0.18), desde: &t, segundos: 1) == [.preguntar(.oclusion)])
        #expect(v.preguntas[.oclusion] == 2)
    }

    @Test func reiniciarOlvidaLaBusquedaAnterior() {
        var v = VigilanteDeFin(), t = 0.0
        _ = durante(&v, visto(0.28), desde: &t, segundos: 1)
        _ = durante(&v, oculto(medida: 0.18), desde: &t, segundos: 1)
        v.reiniciar()
        #expect(!v.preguntando)
        #expect(v.preguntas.isEmpty)
    }

    @Test func frases() {
        #expect(FinDeBusqueda.fraseConfirmado(nombre: "gafas") == "Hecho. Búsqueda de gafas terminada.")
        #expect(FinDeBusqueda.fraseTiempoAgotado(nombre: "llaves").contains("3 minutos"))
        #expect(FinDeBusqueda.frasePregunta(primera: false) == "¿Lo tienes?")
        #expect(FinDeBusqueda.frasePregunta(primera: true).contains("Toca dos veces"))
        #expect(FinDeBusqueda.frasePregunta(primera: true).contains("no es esto"))
    }
}
