// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
@testable import Nucleo

@Suite("Vocabulario háptico del guiado (RF-04, D09)")
struct VocabularioHapticoTests {
    /// Criterio de RF-04: al menos 3 niveles distinguibles. Entre 2 m, 1 m, 0,5 m y pegado al objeto
    /// el ritmo cambia cada vez más de un 25 %, muy por encima de lo que se distingue en un ritmo.
    @Test func hayAlMenosTresNivelesDeRitmoDistinguibles() throws {
        let intervalos = try [1.99, 1.0, 0.5, 0.3].map {
            try #require(PatronHaptico.intervalo(paraDistancia: Float($0), maxima: 2.0))
        }
        for (lejos, cerca) in zip(intervalos, intervalos.dropFirst()) {
            #expect(cerca < lejos * 0.75)
        }
    }

    @Test func distanciaARitmoEsMonotonaEnTodoElRango() throws {
        let intervalos = try stride(from: Float(0), to: 2, by: 0.01).map {
            try #require(PatronHaptico.intervalo(paraDistancia: $0, maxima: 2.0))
        }
        #expect(intervalos == intervalos.sorted())
    }

    @Test func masCentradoMasFuerte() {
        let intensidades = stride(from: Float(-0.2), through: 1.2, by: 0.1).map(PatronHaptico.intensidad(paraCentrado:))
        #expect(intensidades == intensidades.sorted())
        #expect(intensidades.first == PatronHaptico.intensidadMinimaGuiado)
        #expect(intensidades.last == 1)
    }

    @Test func guiadoObstaculoYDesconocidoSeDistinguenPorLaForma() throws {
        let toque = try #require(PatronHaptico.eventos(pulso: .toque, intensidad: 1, intervalo: 0.3).first)
        let zumbido = try #require(PatronHaptico.eventos(pulso: .zumbido, intensidad: 1, intervalo: 0.3).first)
        let suave = try #require(PatronHaptico.eventos(pulso: .suave, intensidad: 0.4, intervalo: 1.2).first)
        #expect(toque.duracion == 0 && toque.nitidez > 0.9)      // golpe seco
        #expect(zumbido.duracion > 0.05 && zumbido.nitidez < 0.2) // vibración sostenida y grave
        #expect(suave.duracion == 0 && suave.nitidez < 0.2)      // golpe sordo
        // El toque descentrado es más débil y menos seco, pero sigue siendo un golpe.
        let lateral = try #require(PatronHaptico.eventos(pulso: .toque, intensidad: PatronHaptico.intensidadMinimaGuiado,
                                                         intervalo: 0.3).first)
        #expect(lateral.duracion == 0 && lateral.nitidez < toque.nitidez)
    }

    @Test func elZumbidoNoSeFundeConElSiguiente() throws {
        for intervalo in [PatronHaptico.intervaloMinimo, 0.2, PatronHaptico.intervaloMaximo] {
            let e = try #require(PatronHaptico.eventos(pulso: .zumbido, intensidad: 1, intervalo: intervalo).first)
            #expect(e.duracion < intervalo)
        }
    }

    @Test func cadaHitoTieneSuPatron() {
        let patrones = SenalDeHito.allCases.map(PatronHaptico.eventos(hito:))
        // Ningún hito se confunde con otro (D15 añade pregunta y terminado).
        for i in patrones.indices { for j in patrones.indices where j > i { #expect(patrones[i] != patrones[j]) } }
        for p in patrones {
            #expect(PatronHaptico.duracion(p) > 0 && PatronHaptico.duracion(p) < 1)
            #expect(p.map(\.tiempo) == p.map(\.tiempo).sorted())
        }
    }
}

@Suite("Guiado sonoro (RF-17)")
struct PatronSonoroTests {
    private func energia(_ muestras: [Float]) -> Float { muestras.reduce(0) { $0 + $1 * $1 } }

    @Test func elTonoSuenaPorElLadoDelObjeto() {
        let izquierda = PatronSonoro.tono(frecuencia: 440, paneo: -1)
        #expect(energia(izquierda.izquierda) > 1 && energia(izquierda.derecha) < 1e-6)
        let derecha = PatronSonoro.tono(frecuencia: 440, paneo: 1)
        #expect(energia(derecha.derecha) > 1 && energia(derecha.izquierda) < 1e-6)
        let centro = PatronSonoro.tono(frecuencia: 440, paneo: 0)
        #expect(abs(energia(centro.izquierda) - energia(centro.derecha)) < 1e-3)
        let algoALaDerecha = PatronSonoro.tono(frecuencia: 440, paneo: 0.4)
        #expect(energia(algoALaDerecha.derecha) > energia(algoALaDerecha.izquierda))
    }

    @Test func elPaneoConservaLaPotencia() {
        for paneo in stride(from: Float(-1), through: 1, by: 0.1) {
            let (i, d) = PatronSonoro.ganancias(paneo: paneo)
            #expect(abs(i * i + d * d - 1) < 1e-5)
        }
        #expect(PatronSonoro.ganancias(paneo: -5).izquierda == 1)  // fuera de rango se satura
    }

    @Test func masCentradoMasAgudo() {
        let frecuencias = stride(from: Float(0), through: 1, by: 0.1).map { PatronSonoro.frecuencia(centrado: $0) }
        #expect(frecuencias == frecuencias.sorted())
        #expect(frecuencias.first == PatronSonoro.frecuenciaLateral)
        #expect(abs(frecuencias.last! - PatronSonoro.frecuenciaCentrada) < 1e-9)
        #expect(PatronSonoro.frecuencia(centrado: 1, detras: true) < PatronSonoro.frecuenciaLateral)
    }

    @Test func laPosicionLateralSeSaturaEnLosBordesDeLaImagen() {
        #expect(PatronSonoro.lateral(xNormalizada: 0.5) == 0)
        #expect(PatronSonoro.lateral(xNormalizada: 0) == -1 && PatronSonoro.lateral(xNormalizada: 1) == 1)
        #expect(PatronSonoro.lateral(azimut: 0) == 0)
        #expect(PatronSonoro.lateral(azimut: .pi / 2) == 1 && PatronSonoro.lateral(azimut: -.pi) == -1)
        #expect(abs(PatronSonoro.lateral(azimut: PatronSonoro.semicampoHorizontal / 2) - 0.5) < 1e-6)
        #expect(PatronSonoro.centrado(lateral: -1) == 0 && PatronSonoro.centrado(lateral: 0) == 1)
    }

    @Test func elTonoEmpiezaYAcabaEnSilencioYTieneLaFrecuenciaPedida() {
        let t = PatronSonoro.tono(frecuencia: 880, paneo: 0, duracion: 0.05)
        #expect(t.izquierda.count == 2205)
        #expect(abs(t.izquierda.first!) < 1e-4 && abs(t.izquierda.last!) < 1e-2)
        #expect(t.izquierda.map(abs).max()! <= 0.71)
        // 880 Hz durante 50 ms = 44 ciclos = 88 cruces por cero (±1 por los extremos).
        let cruces = zip(t.izquierda, t.izquierda.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
        #expect(abs(cruces - 88) <= 2)
    }

    @Test func cadaHitoSuenaDistinto() {
        let localizado = PatronSonoro.notas(hito: .localizado).map(\.frecuencia)
        let encontrado = PatronSonoro.notas(hito: .encontrado).map(\.frecuencia)
        let perdido = PatronSonoro.notas(hito: .perdido).map(\.frecuencia)
        #expect(localizado == localizado.sorted() && encontrado == encontrado.sorted())  // ascendentes
        #expect(perdido == perdido.sorted(by: >))                                        // descendente
        #expect(encontrado.count > localizado.count)
        let melodia = PatronSonoro.melodia(PatronSonoro.notas(hito: .encontrado))
        #expect(melodia.izquierda.count == melodia.derecha.count)
        #expect(abs(Double(melodia.izquierda.count) / PatronSonoro.frecuenciaDeMuestreo - 0.40) < 0.01)
    }
}
