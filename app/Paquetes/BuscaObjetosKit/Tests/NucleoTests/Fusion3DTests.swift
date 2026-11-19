// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
import simd
@testable import Nucleo

/// Intrínsecos típicos del iPhone 14 Pro Max a 1920 × 1440.
private let intrinsecos = simd_float3x3(SIMD3(1450, 0, 0), SIMD3(0, 1450, 0), SIMD3(960, 720, 1))

/// Móvil en vertical en `posicion`, mirando en horizontal hacia −z del mundo: la x de la cámara es
/// «abajo» del móvil, la y es la derecha del usuario y la z apunta hacia el usuario.
private func camaraVertical(en posicion: SIMD3<Float> = .zero) -> PoseDeCamara {
    PoseDeCamara(transformacion: simd_float4x4(SIMD4(0, -1, 0, 0), SIMD4(1, 0, 0, 0), SIMD4(0, 0, 1, 0),
                                               SIMD4(posicion, 1)),
                 intrinsecos: intrinsecos, ancho: 1920, alto: 1440)
}

/// Móvil apuntando al suelo, con su parte alta hacia −z del mundo (delante del usuario).
private func camaraHaciaElSuelo() -> PoseDeCamara {
    PoseDeCamara(transformacion: simd_float4x4(SIMD4(0, 0, 1, 0), SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0),
                                               SIMD4(0, 1, 0, 1)),
                 intrinsecos: intrinsecos, ancho: 1920, alto: 1440)
}

private func cerca(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ tolerancia: Float = 1e-3) -> Bool {
    simd_distance(a, b) < tolerancia
}

private let grados: Float = .pi / 180

@Suite("Fusión 3D: de la imagen al mundo (RF-03)")
struct ProyeccionTests {
    @Test func elCentroDeLaImagenQuedaDelanteALaProfundidadMedida() {
        let p = Fusion3D.puntoEnMundo(x: 0.5, y: 0.5, profundidad: 1.2, camara: camaraVertical())
        #expect(cerca(p, SIMD3(0, 0, -1.2)))
    }

    @Test func derechaYArribaDeLaImagenSonDerechaYArribaDelMundo() {
        let derecha = Fusion3D.puntoEnMundo(x: 0.75, y: 0.5, profundidad: 1, camara: camaraVertical())
        #expect(derecha.x > 0.2 && abs(derecha.y) < 1e-3 && abs(derecha.z + 1) < 1e-3)
        let arriba = Fusion3D.puntoEnMundo(x: 0.5, y: 0.25, profundidad: 1, camara: camaraVertical())
        #expect(arriba.y > 0.2 && abs(arriba.x) < 1e-3)
    }

    @Test func laPosicionDeLaCamaraSeSuma() {
        let p = Fusion3D.puntoEnMundo(x: 0.5, y: 0.5, profundidad: 2, camara: camaraVertical(en: SIMD3(1, 1.4, -3)))
        #expect(cerca(p, SIMD3(1, 1.4, -5)))
    }

    @Test(arguments: [(0.5, 0.5, Float(0.3)), (0.1, 0.9, Float(1.7)), (0.8, 0.2, Float(3.0))])
    func proyectarEsLaInversa(x: Double, y: Double, profundidad: Float) throws {
        let camara = camaraVertical(en: SIMD3(0.4, 1.3, 0.2))
        let punto = Fusion3D.puntoEnMundo(x: x, y: y, profundidad: profundidad, camara: camara)
        let vuelta = try #require(Fusion3D.proyectar(punto, camara: camara))
        #expect(abs(vuelta.x - x) < 1e-4 && abs(vuelta.y - y) < 1e-4)
        #expect(abs(vuelta.profundidad - profundidad) < 1e-4)
    }

    @Test func loQueQuedaDetrasNoSeProyecta() {
        #expect(Fusion3D.proyectar(SIMD3(0, 0, 1), camara: camaraVertical()) == nil)
    }
}

@Suite("Fusión 3D: dirección y distancia fuera del encuadre (RF-03)")
struct PosicionRelativaTests {
    @Test func delanteYEnEncuadre() {
        let r = Fusion3D.posicionRelativa(de: SIMD3(0, 0, -2), camara: camaraVertical())
        #expect(abs(r.distancia - 2) < 1e-4 && abs(r.azimut) < 1e-4)
        #expect(r.direccion == .delante && r.enEncuadre)
    }

    @Test func aLosLadosYDetras() {
        let camara = camaraVertical()
        let derecha = Fusion3D.posicionRelativa(de: SIMD3(1, 0, -1), camara: camara)
        #expect(abs(derecha.azimut - 45 * grados) < 1e-3)
        #expect(derecha.direccion == .derecha && !derecha.enEncuadre)
        #expect(Fusion3D.posicionRelativa(de: SIMD3(-1, 0, 0), camara: camara).direccion == .izquierda)
        let detras = Fusion3D.posicionRelativa(de: SIMD3(0.1, 0, 1.5), camara: camara)
        #expect(detras.direccion == .detras && detras.proyeccion == nil && !detras.enEncuadre)
    }

    @Test func alGirarElMovilElObjetoCambiaDeLado() {
        // Giro de 90° a la izquierda sobre la vertical: lo que estaba delante pasa a la derecha.
        var camara = camaraVertical()
        let giro = simd_float4x4(simd_quatf(angle: 90 * grados, axis: SIMD3(0, 1, 0)))
        camara.transformacion = giro * camara.transformacion
        let r = Fusion3D.posicionRelativa(de: SIMD3(0, 0, -2), camara: camara)
        #expect(abs(r.azimut - 90 * grados) < 1e-3 && r.direccion == .derecha)
        #expect(abs(r.distancia - 2) < 1e-4)
    }

    @Test func laDistanciaEsEnLineaRectaYLaElevacionTieneSigno() {
        let r = Fusion3D.posicionRelativa(de: SIMD3(0, -1, -1), camara: camaraVertical())
        #expect(abs(r.distancia - Float(2).squareRoot()) < 1e-4)
        #expect(abs(r.elevacion + 45 * grados) < 1e-3)
        #expect(r.direccion == .delante)
    }

    @Test func apuntandoAlSueloMandaLaParteAltaDelMovil() {
        let camara = camaraHaciaElSuelo()  // a 1 m del suelo
        let delante = Fusion3D.posicionRelativa(de: SIMD3(0, 0, -0.3), camara: camara)
        #expect(delante.direccion == .delante && delante.enEncuadre)
        let derecha = Fusion3D.posicionRelativa(de: SIMD3(0.8, 0, 0), camara: camara)
        #expect(derecha.direccion == .derecha && !derecha.enEncuadre)
        #expect(Fusion3D.posicionRelativa(de: SIMD3(0, 0, 1.5), camara: camara).direccion == .detras)
    }

    @Test func sectoresDeLaDireccion() {
        #expect(Direccion(azimut: 5 * grados) == .delante)
        #expect(Direccion(azimut: -40 * grados) == .izquierda)
        #expect(Direccion(azimut: 100 * grados) == .derecha)
        #expect(Direccion(azimut: -170 * grados) == .detras)
        #expect(Direccion.detras.hablada == "detrás de ti")
    }
}

@Suite("Fusión 3D: seguimiento del punto (RF-03)")
struct PistaDeObjetoTests {
    private let p = SIMD3<Float>(0, 0.7, -1.5)

    @Test func naceConLaPrimeraMedidaYSeSuaviza() throws {
        var pista = PistaDeObjeto()
        #expect(pista.observar(p, distanciaCamara: 1.5, ahora: 0) == .creada)
        #expect(pista.observar(p + SIMD3(0.1, 0, 0), distanciaCamara: 1.5, ahora: 0.03) == .actualizada)
        let x = try #require(pista.posicion).x
        #expect(abs(x - 0.03) < 1e-4)  // 30 % de la medida nueva
        #expect(pista.observaciones == 2)
    }

    @Test func elRuidoDelLidarSePromedia() throws {
        var pista = PistaDeObjeto()
        for i in 0..<60 {
            let ruido = SIMD3<Float>(i % 2 == 0 ? 0.03 : -0.03, 0, i % 3 == 0 ? 0.02 : -0.01)
            pista.observar(p + ruido, distanciaCamara: 1.5, ahora: Double(i) / 30)
        }
        #expect(simd_distance(try #require(pista.posicion), p) < 0.03)
    }

    @Test func unaMedidaSueltaEnOtroSitioNoMueveElPunto() {
        var pista = PistaDeObjeto()
        pista.observar(p, distanciaCamara: 1.5, ahora: 0)
        #expect(pista.observar(p + SIMD3(1, 0, 0), distanciaCamara: 1.5, ahora: 0.1) == .enDuda)
        #expect(pista.posicion == p)
        // Vuelve a verse en su sitio: la duda se olvida.
        #expect(pista.observar(p, distanciaCamara: 1.5, ahora: 0.2) == .actualizada)
        #expect(pista.observar(p + SIMD3(1, 0, 0), distanciaCamara: 1.5, ahora: 0.3) == .enDuda)
        #expect(pista.observar(p + SIMD3(1, 0, 0), distanciaCamara: 1.5, ahora: 0.4) == .enDuda)
    }

    @Test func sisSeVeTresVecesSeguidasEnOtroSitioSeMuda() throws {
        var pista = PistaDeObjeto()
        pista.observar(p, distanciaCamara: 1.5, ahora: 0)
        let nuevo = p + SIMD3<Float>(0.8, 0, 0.2)
        #expect(pista.observar(nuevo, distanciaCamara: 1.5, ahora: 0.1) == .enDuda)
        #expect(pista.observar(nuevo, distanciaCamara: 1.5, ahora: 0.2) == .enDuda)
        #expect(pista.observar(nuevo, distanciaCamara: 1.5, ahora: 0.3) == .reubicada)
        #expect(simd_distance(try #require(pista.posicion), nuevo) < 1e-4)
    }

    @Test func elSaltoAdmitidoCreceConLaDistancia() {
        var pista = PistaDeObjeto()
        pista.observar(p, distanciaCamara: 3, ahora: 0)
        // A 3 m se admiten 0,45 m (15 %); a 0,5 m, solo el mínimo de 0,25 m.
        #expect(pista.observar(p + SIMD3(0.4, 0, 0), distanciaCamara: 3, ahora: 0.1) == .actualizada)
        var cerca = PistaDeObjeto()
        cerca.observar(p, distanciaCamara: 0.5, ahora: 0)
        #expect(cerca.observar(p + SIMD3(0.4, 0, 0), distanciaCamara: 0.5, ahora: 0.1) == .enDuda)
    }

    /// Criterio de aceptación de RF-03: el ancla se conserva al menos 10 s fuera del encuadre.
    @Test func aguantaMasDeDiezSegundosFueraDeEncuadreYLuegoCaduca() {
        var pista = PistaDeObjeto()
        Self.verSostenido(&pista, p)
        var t = 0.0
        while t < 14.9 {
            t += 1.0 / 30
            do { let vivo = pista.avanzarSinVer(enEncuadre: false, ahora: t); #expect(vivo) }
        }
        #expect(pista.posicion != nil)
        while t < 15.2 { t += 1.0 / 30; pista.avanzarSinVer(enEncuadre: false, ahora: t) }
        #expect(pista.posicion == nil)
    }

    @Test func siDeberiaVerseYNoSeVeCaducaAntes() {
        var pista = PistaDeObjeto()
        Self.verSostenido(&pista, p)
        var t = 0.0
        while t < 3.9 { t += 1.0 / 30; do { let vivo = pista.avanzarSinVer(enEncuadre: true, ahora: t); #expect(vivo) } }
        while t < 4.2 { t += 1.0 / 30; pista.avanzarSinVer(enEncuadre: true, ahora: t) }
        #expect(pista.posicion == nil)
    }

    @Test func alVolverAEncuadreTrasUnGiroLargoNoCaducaDeGolpe() {
        var pista = PistaDeObjeto()
        Self.verSostenido(&pista, p)
        var t = 0.0
        while t < 9 { t += 1.0 / 30; pista.avanzarSinVer(enEncuadre: false, ahora: t) }
        // Entra en la imagen: tiene 4 s para que el detector lo confirme, no 0.
        while t < 12 { t += 1.0 / 30; do { let vivo = pista.avanzarSinVer(enEncuadre: true, ahora: t); #expect(vivo) } }
        #expect(pista.observar(p, distanciaCamara: 1.5, ahora: t) == .actualizada)
        // Verlo pone los contadores a cero.
        while t < 25 { t += 1.0 / 30; do { let vivo = pista.avanzarSinVer(enEncuadre: false, ahora: t); #expect(vivo) } }
    }

    @Test func unHuecoLargoEntreFotogramasNoCuentaEntero() {
        var pista = PistaDeObjeto()
        pista.observar(p, distanciaCamara: 1.5, ahora: 0)
        do { let vivo = pista.avanzarSinVer(enEncuadre: false, ahora: 60); #expect(vivo) }  // app en segundo plano un minuto
    }

    @Test func laCorreccionDeARKitMueveElPunto() throws {
        var pista = PistaDeObjeto()
        pista.observar(p, distanciaCamara: 1.5, ahora: 0)
        var delta = matrix_identity_float4x4
        delta.columns.3 = SIMD4(0.05, 0, -0.02, 1)
        pista.corregir(delta)
        #expect(simd_distance(try #require(pista.posicion), p + SIMD3(0.05, 0, -0.02)) < 1e-5)
    }

    @Test func reiniciarLoOlvida() {
        var pista = PistaDeObjeto()
        pista.observar(p, distanciaCamara: 1.5, ahora: 0)
        pista.reiniciar()
        #expect(pista.posicion == nil && pista.observaciones == 0)
        do { let vivo = pista.avanzarSinVer(enEncuadre: false, ahora: 1); #expect(!vivo) }
    }

    /// Objeto visto de forma sostenida: 12 medidas en 0,4 s, la última en t = 0.
    static func verSostenido(_ pista: inout PistaDeObjeto, _ p: SIMD3<Float>) {
        for i in 0..<12 { pista.observar(p, distanciaCamara: 1.5, ahora: Double(i - 11) / 30) }
    }

    /// Memoria según la confianza (2026-11-19): un destello se olvida a los 3 s, dentro o fuera de la imagen.
    @Test func unDestelloSeOlvidaATresSegundos() {
        for enEncuadre in [false, true] {
            var pista = PistaDeObjeto()
            pista.observar(p, distanciaCamara: 1.5, ahora: 0)
            var t = 0.0
            while t < 2.9 { t += 1.0 / 30; do { let vivo = pista.avanzarSinVer(enEncuadre: enEncuadre, ahora: t); #expect(vivo) } }
            while t < 3.2 { t += 1.0 / 30; pista.avanzarSinVer(enEncuadre: enEncuadre, ahora: t) }
            #expect(pista.posicion == nil)
        }
    }
}

