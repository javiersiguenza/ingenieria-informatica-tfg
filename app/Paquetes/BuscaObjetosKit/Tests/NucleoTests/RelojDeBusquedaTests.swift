// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only

import Testing
@testable import Nucleo

@Suite("Tiempo activo de la búsqueda")
struct RelojDeBusquedaTests {
    @Test func elSegundoPlanoNoCuenta() {
        // La búsqueda de 765 s del 2026-11-19: 28 s activos y el resto suspendida.
        var r = RelojDeBusqueda(inicio: 100)
        r.pausar(128)
        #expect(r.activo(800) == 28)
        #expect(r.reanudar(865) == 737)
        #expect(r.activo(870) == 33)
        #expect(r.restante(de: FinDeBusqueda.tiempoMaximo, 870) == 147)
    }

    @Test func variasPausasSeSuman() {
        var r = RelojDeBusqueda(inicio: 0)
        r.pausar(10); r.reanudar(30)
        r.pausar(40); r.reanudar(45)
        #expect(r.activo(50) == 25)
    }

    @Test func pausarDosVecesNoMueveElComienzoDeLaPausa() {
        var r = RelojDeBusqueda(inicio: 0)
        r.pausar(10)
        r.pausar(20)
        #expect(r.reanudar(25) == 15)
        #expect(r.reanudar(30) == nil)
        #expect(r.activo(30) == 15)
    }

    @Test func elTiempoRestanteNuncaEsNegativo() {
        #expect(RelojDeBusqueda(inicio: 0).restante(de: 180, 500) == 0)
    }
}
