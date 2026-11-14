// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
import simd
@testable import Nucleo

/// Escena: suelo a 0 m, mesa de 1,2 × 0,6 m a 0,75 m centrada en (0, −1) y una balda encima a 1,20 m.
@Suite("Apoyo del objeto: geometría del modo inspección (RF-18, D10)")
struct ApoyoDelObjetoTests {
    static let suelo = PlanoHorizontal(centro: SIMD3(0, 0, 0), ancho: 4, largo: 4)
    static let mesa = PlanoHorizontal(centro: SIMD3(0, 0.75, -1), ancho: 1.2, largo: 0.6)
    static let balda = PlanoHorizontal(centro: SIMD3(0, 1.20, -1), ancho: 1.2, largo: 0.3)
    static let planos = [suelo, mesa, balda]

    @Test func elPlanoCubreSuRectanguloConMargen() {
        #expect(Self.mesa.altura == 0.75)
        #expect(Self.mesa.cubre(SIMD3(0.55, 0.8, -1.25), margen: 0))
        #expect(!Self.mesa.cubre(SIMD3(0.65, 0.8, -1), margen: 0))
        #expect(Self.mesa.cubre(SIMD3(0.65, 0.8, -1), margen: 0.10))
        #expect(!Self.mesa.cubre(SIMD3(0, 0.8, -1.45), margen: 0.10))
    }

    @Test func elPlanoGiradoSeCompruebaEnSusEjes() {
        // La misma mesa girada 90°: ahora es larga en z y estrecha en x.
        var t = simd_float4x4(simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 1, 0)))
        t.columns.3 = SIMD4<Float>(0, 0.75, -1, 1)
        let girada = PlanoHorizontal(transformacion: t, ancho: 1.2, largo: 0.6)
        #expect(girada.cubre(SIMD3(0, 0.8, -1.55), margen: 0))
        #expect(!girada.cubre(SIMD3(0.55, 0.8, -1), margen: 0))
    }

    @Test func eligeElPlanoQueEstaJustoDebajoDelObjeto() {
        // Gafas sobre la mesa: ni el suelo (demasiado abajo) ni la balda (encima).
        #expect(ApoyoDelObjeto.estimar(objeto: SIMD3(0.2, 0.77, -1.1), planos: Self.planos).alturaDelPlano == 0.75)
        // Libro en la balda.
        #expect(ApoyoDelObjeto.estimar(objeto: SIMD3(0.2, 1.30, -1.0), planos: Self.planos).alturaDelPlano == 1.20)
        // Zapatilla en el suelo, debajo de la mesa.
        #expect(ApoyoDelObjeto.estimar(objeto: SIMD3(0.2, 0.05, -1.0), planos: Self.planos).alturaDelPlano == 0)
        // El LiDAR mide el objeto 3 cm por debajo del plano estimado: se admite.
        #expect(ApoyoDelObjeto.estimar(objeto: SIMD3(0, 0.72, -1), planos: Self.planos).alturaDelPlano == 0.75)
    }

    @Test func sinPlanoDebajoNoSeInventaNinguno() {
        // Fuera del rectángulo de la mesa (ARKit no la ha extendido hasta ahí) y a 0,75 m del suelo.
        #expect(ApoyoDelObjeto.estimar(objeto: SIMD3(1.5, 0.77, -1), planos: Self.planos).alturaDelPlano == nil)
        // Colgado a 40 cm sobre la mesa: demasiado alto para estar apoyado en ella.
        #expect(ApoyoDelObjeto.estimar(objeto: SIMD3(0, 1.17, -0.8), planos: [Self.suelo, Self.mesa]).alturaDelPlano == nil)
        #expect(ApoyoDelObjeto.estimar(objeto: SIMD3(0, 0.77, -1), planos: [PlanoHorizontal]()).alturaDelPlano == nil)
    }

    @Test func elTopeDependeDeLaAlturaDelObjeto() {
        // Gafas (centro a 2 cm del tablero): cima a 0,79 m y tope 20 cm por encima.
        let gafas = ApoyoDelObjeto(objeto: SIMD3(0, 0.77, -1), alturaDelPlano: 0.75)
        #expect(abs(gafas.cimaDelObjeto - 0.79) < 1e-5 && abs(gafas.tope - 0.99) < 1e-5)
        // Botella (centro a 12 cm): la propia botella llega a 0,99 m y no puede contar como obstáculo.
        let botella = ApoyoDelObjeto(objeto: SIMD3(0, 0.87, -1), alturaDelPlano: 0.75)
        #expect(abs(botella.tope - 1.19) < 1e-5)
        // Sin plano solo se conoce el centro del objeto.
        #expect(abs(ApoyoDelObjeto(objeto: SIMD3(0, 0.87, -1)).tope - 1.07) < 1e-5)
        // Un plano medido algo por encima del objeto no baja el tope.
        #expect(abs(ApoyoDelObjeto(objeto: SIMD3(0, 0.72, -1), alturaDelPlano: 0.75).tope - 0.92) < 1e-5)
    }

    @Test func laMesaExplicaElObstaculoYLaParedNo() {
        let gafas = ApoyoDelObjeto(objeto: SIMD3(0, 0.77, -1), alturaDelPlano: 0.75)
        #expect(gafas.explica(cimaDelObstaculo: 0.75))   // borde de la mesa
        #expect(gafas.explica(cimaDelObstaculo: 0.45))   // silla metida bajo la mesa
        #expect(gafas.explica(cimaDelObstaculo: 0.87))   // taza junto a las gafas
        #expect(!gafas.explica(cimaDelObstaculo: 1.30))  // pared, mueble alto, persona
    }
}
