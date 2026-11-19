// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Pruebas de la comprobación automática al localizar (2026-11-19): qué sitios se preguntan, el
// descarte temporal y la vuelta como «dudoso».

import Testing
@testable import Nucleo

@Suite("Comprobación automática al localizar")
struct VerificacionAutomaticaTests {
    let funda = SIMD3<Float>(0.3, 0.75, -0.4)
    let raton = SIMD3<Float>(-0.2, 0.75, -0.5)

    @Test func cadaSitioSePreguntaUnaVez() {
        var v = VerificacionAutomatica()
        #expect(v.debeComprobar(raton))
        v.aceptar(raton)
        #expect(!v.debeComprobar(raton + SIMD3(0.05, 0, 0)))   // el mismo sitio, con el error del ancla
        #expect(v.debeComprobar(funda))
    }

    @Test func unNoApartaElSitioVeinteSegundosYLuegoVuelveComoDudoso() {
        var v = VerificacionAutomatica()
        v.apartar(funda, ahora: 100)
        #expect(!v.debeComprobar(funda))
        #expect(v.apartadosVigentes(ahora: 110) == [funda])
        #expect(v.vencer(ahora: 119.9).isEmpty)
        #expect(v.vencer(ahora: 120.1) == [funda])
        #expect(v.apartadosVigentes(ahora: 121).isEmpty)
        // Vuelve sin volver a preguntar, y marcado como dudoso.
        #expect(!v.debeComprobar(funda))
        #expect(v.esDudoso(funda))
        #expect(!v.esDudoso(raton))
    }

    @Test func reiniciarOlvidaTodo() {
        var v = VerificacionAutomatica()
        v.aceptar(raton)
        v.apartar(funda, ahora: 0)
        v.reiniciar()
        #expect(v.debeComprobar(raton) && v.debeComprobar(funda))
        #expect(v.apartadosVigentes(ahora: 1).isEmpty)
    }

    @Test func frases() {
        #expect(VerificacionAutomatica.fraseConfirmado(nombre: "ratón", direccion: .derecha) == "Sí, parece ratón, a tu derecha.")
        #expect(VerificacionAutomatica.fraseConfirmado(nombre: "ratón") == "Sí, parece ratón.")
        #expect(VerificacionAutomatica.fraseApartado(nombre: "ratón").contains("no parece ratón"))
        #expect(VerificacionAutomatica.fraseVuelta(nombre: "ratón").contains("puede que sí sea ratón"))
    }
}
