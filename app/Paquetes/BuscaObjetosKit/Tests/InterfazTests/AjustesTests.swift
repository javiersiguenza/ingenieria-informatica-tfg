// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Ajustes de la app frente a la configuración remota (A08): el valor por defecto de la comprobación
// con el modelo de visión que llega del servidor solo se aplica mientras no se haya elegido en
// Ajustes, y otros ajustes no cuentan como elección.

import Foundation
import Testing
@testable import Interfaz

@MainActor
@Suite("Ajustes y configuración remota")
struct AjustesTests {
    static func preferencias() -> UserDefaults {
        let nombre = "ajustes.\(UUID().uuidString)"
        let p = UserDefaults(suiteName: nombre)!
        p.removePersistentDomain(forName: nombre)
        return p
    }

    @Test func deFabricaLaComprobacionEstaActivadaYSinElegir() {
        let ajustes = AjustesDeLaApp(preferencias: Self.preferencias())
        #expect(ajustes.comprobacionAutomatica)
        #expect(!ajustes.comprobacionElegida)
    }

    @Test func elValorDelServidorSeAplicaYNoCuentaComoEleccion() {
        let p = Self.preferencias()
        let ajustes = AjustesDeLaApp(preferencias: p)
        ajustes.aplicarPorDefecto(comprobacion: false)
        #expect(!ajustes.comprobacionAutomatica)
        #expect(!ajustes.comprobacionElegida)
        // Se conserva entre arranques y el servidor puede volver a cambiarlo.
        let otroArranque = AjustesDeLaApp(preferencias: p)
        #expect(!otroArranque.comprobacionAutomatica)
        #expect(!otroArranque.comprobacionElegida)
        otroArranque.aplicarPorDefecto(comprobacion: true)
        #expect(otroArranque.comprobacionAutomatica)
    }

    @Test func loElegidoEnAjustesNoLoMueveElServidor() {
        let p = Self.preferencias()
        let ajustes = AjustesDeLaApp(preferencias: p)
        ajustes.comprobacionAutomatica = false
        #expect(ajustes.comprobacionElegida)
        ajustes.aplicarPorDefecto(comprobacion: true)
        #expect(!ajustes.comprobacionAutomatica)
        let otroArranque = AjustesDeLaApp(preferencias: p)
        otroArranque.aplicarPorDefecto(comprobacion: true)
        #expect(!otroArranque.comprobacionAutomatica)
    }

    @Test func cambiarOtroAjusteNoFijaLaComprobacion() {
        let p = Self.preferencias()
        let ajustes = AjustesDeLaApp(preferencias: p)
        ajustes.velocidadVoz = 0.8
        ajustes.vozActiva = false
        #expect(!ajustes.comprobacionElegida)
        ajustes.aplicarPorDefecto(comprobacion: false)
        #expect(!ajustes.comprobacionAutomatica)
    }

    @Test func quienLaTeniaDesactivadaAntesDeEstaVersionLaConserva() {
        let p = Self.preferencias()
        p.set(false, forKey: "ajustes.comprobacionAutomatica")
        let ajustes = AjustesDeLaApp(preferencias: p)
        #expect(ajustes.comprobacionElegida)
        ajustes.aplicarPorDefecto(comprobacion: true)
        #expect(!ajustes.comprobacionAutomatica)
    }
}
