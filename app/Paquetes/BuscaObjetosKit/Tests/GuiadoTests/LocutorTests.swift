// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Pruebas de la voz única (D18): velocidad elegida y prioridad de los anuncios de VoiceOver.

import Testing
@testable import Guiado

@Suite("Locutor")
struct LocutorTests {
    @Test func velocidadDeLaVoz() {
        #expect(abs(Locutor.tasa(0.5) - 0.55) < 0.0001)  // la de siempre (D09)
        #expect(abs(Locutor.tasa(0) - 0.40) < 0.0001)
        #expect(abs(Locutor.tasa(1) - 0.70) < 0.0001)
        #expect(Locutor.tasa(-1) == Locutor.tasa(0))
        #expect(Locutor.tasa(3) == Locutor.tasa(1))
    }

    @Test func conVoiceOverElPeligroInterrumpeYLaRutinaEspera() {
        #expect(Locutor.prioridadDeAnuncio(.peligro, encolado: false) == .high)
        #expect(Locutor.prioridadDeAnuncio(.novedad, encolado: false) == .default)
        #expect(Locutor.prioridadDeAnuncio(.novedad, encolado: true) == .low)
        #expect(Locutor.prioridadDeAnuncio(.rutina, encolado: false) == .low)
    }
}
