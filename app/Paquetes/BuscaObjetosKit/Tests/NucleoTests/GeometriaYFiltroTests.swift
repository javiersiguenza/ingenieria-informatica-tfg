// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only

import Testing
@testable import Nucleo

@Suite("Geometría del letterbox y orientación")
struct GeometriaTests {
    // Sensor 1920 × 1440 → imagen vertical 1440 × 1920 → 480 × 640 con bandas de 80 px a los lados.
    let caja = Letterbox(ancho: 1440, alto: 1920)

    @Test func dimensionesDelSensorDelIPhone() {
        #expect(caja.anchoEscalado == 480)
        #expect(caja.altoEscalado == 640)
        #expect(caja.margenX == 80)
        #expect(caja.margenY == 0)
    }

    @Test func esquinasDelHuecoCentral() {
        let a = caja.normalizado(x: 80, y: 0)
        let b = caja.normalizado(x: 560, y: 640)
        #expect(a.x == 0 && a.y == 0)
        #expect(b.x == 1 && b.y == 1)
    }

    @Test func cajaNormalizada() {
        let c = caja.cajaNormalizada(cx: 320, cy: 320, ancho: 48, alto: 64)
        #expect(abs(c.x - 0.45) < 1e-9)
        #expect(abs(c.y - 0.45) < 1e-9)
        #expect(abs(c.ancho - 0.1) < 1e-9)
        #expect(abs(c.alto - 0.1) < 1e-9)
    }

    @Test func retratoASensorEsElGiroInverso() {
        // Arriba a la derecha de la imagen vertical = arriba a la izquierda del sensor.
        let s = Orientacion.retratoASensor(x: 1, y: 0)
        #expect(s.x == 0 && s.y == 0)
        let centro = Orientacion.retratoASensor(x: 0.5, y: 0.5)
        #expect(centro.x == 0.5 && centro.y == 0.5)
    }

    @Test func aspectFillRecortaLosLados() {
        // Imagen 3:4 en una pantalla más alargada (430 × 932): se recorta a izquierda y derecha.
        let centro = AspectFill.aVista(x: 0.5, y: 0.5, anchoImagen: 1440, altoImagen: 1920,
                                       anchoVista: 430, altoVista: 932)
        #expect(abs(centro.x - 215) < 1e-9 && abs(centro.y - 466) < 1e-9)
        let arriba = AspectFill.aVista(x: 0.5, y: 0, anchoImagen: 1440, altoImagen: 1920,
                                       anchoVista: 430, altoVista: 932)
        #expect(abs(arriba.y) < 1e-9)
        let izquierda = AspectFill.aVista(x: 0, y: 0.5, anchoImagen: 1440, altoImagen: 1920,
                                          anchoVista: 430, altoVista: 932)
        #expect(izquierda.x < 0)
    }
}

@Suite("Filtro de detecciones (RF-16)")
struct FiltroDeDeteccionesTests {
    let raton = Candidato(x: 0.4, y: 0.4, ancho: 0.1, alto: 0.1, puntuacion: 0.8)
    let portatil = Candidato(x: 0.2, y: 0.5, ancho: 0.5, alto: 0.3, puntuacion: 0.9)

    @Test func descartaElTamanoImposibleYEligeElSiguiente() {
        var f = FiltroDeDetecciones(minimo: 1, ventana: 1)
        let r = f.filtrar([raton, portatil], umbral: 0.3, rangoTamano: 0.05...0.18) { c in
            (0.6, c == portatil ? 0.35 : 0.10)
        }
        #expect(r.descartadosPorTamano == 1)
        #expect(r.deteccion?.puntuacion == 0.8)
        #expect(r.deteccion?.distancia == 0.6)
        #expect(r.mejorPuntuacion == 0.9)
    }

    @Test func ignoraLoQueNoSuperaElUmbral() {
        var f = FiltroDeDetecciones(minimo: 1, ventana: 1)
        let r = f.filtrar([raton], umbral: 0.85, rangoTamano: nil) { _ in (nil, nil) }
        #expect(r.deteccion == nil)
        #expect(r.mejorPuntuacion == 0.8)
    }

    @Test func sinProfundidadNoDescartaPorTamano() {
        var f = FiltroDeDetecciones(minimo: 1, ventana: 1)
        let r = f.filtrar([portatil], umbral: 0.3, rangoTamano: 0.05...0.18) { _ in (nil, nil) }
        #expect(r.deteccion != nil)
    }

    @Test func exigeKdeN() {
        var f = FiltroDeDetecciones(minimo: 2, ventana: 3)
        let medir: (Candidato) -> (distancia: Float?, ladoMayor: Float?) = { _ in (nil, nil) }
        #expect(f.filtrar([raton], umbral: 0.3, rangoTamano: nil, medir: medir).deteccion == nil)
        #expect(f.filtrar([raton], umbral: 0.3, rangoTamano: nil, medir: medir).deteccion != nil)
    }
}
