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

    // Histéresis (2026-11-19): el caso del vídeo de la prueba, con las puntuaciones medidas en el Mac
    // sobre sus fotogramas: el micrófono negro da 0,128 como «ratón» (umbral calibrado 0,115) y el
    // ratón real 0,83.
    let microfono = Candidato(x: 0.4, y: 0.05, ancho: 0.55, alto: 0.1, puntuacion: 0.128)
    let ratonReal = Candidato(x: 0.3, y: 0.45, ancho: 0.3, alto: 0.2, puntuacion: 0.83)
    let sinMedida: (Candidato) -> (distancia: Float?, ladoMayor: Float?) = { _ in (nil, nil) }

    @Test func unFalsoPositivoDebilNoLocalizaElObjeto() {
        var f = FiltroDeDetecciones()
        for _ in 0..<30 {
            #expect(f.filtrar([microfono], umbral: 0.115, rangoTamano: nil, medir: sinMedida).deteccion == nil)
        }
        #expect(!f.localizado)
    }

    @Test func localizarExigeCincoDeOchoYDespuesBastaElUmbralCalibrado() {
        var f = FiltroDeDetecciones()
        var confirmadas: [Bool] = []
        for _ in 0..<5 { confirmadas.append(f.filtrar([ratonReal], umbral: 0.115, rangoTamano: nil, medir: sinMedida).deteccion != nil) }
        #expect(confirmadas == [false, false, false, false, true])
        #expect(f.localizado)
        // Ya localizado, una puntuación débil (0,13 > 0,115) sigue valiendo: el objeto se aleja o se gira.
        let debil = Candidato(x: 0.3, y: 0.45, ancho: 0.3, alto: 0.2, puntuacion: 0.13)
        #expect(f.filtrar([debil], umbral: 0.115, rangoTamano: nil, medir: sinMedida).deteccion != nil)
    }

    @Test func unDestelloNoBastaParaLocalizar() {
        var f = FiltroDeDetecciones()
        // Tres fotogramas buenos sueltos entre fallos: con 3 de 5 se habría confirmado.
        let secuencia = [true, true, false, true, false, false, false, false, false, false]
        for bueno in secuencia {
            #expect(f.filtrar(bueno ? [ratonReal] : [], umbral: 0.115, rangoTamano: nil, medir: sinMedida).deteccion == nil)
        }
    }

    @Test func perdidoDelTodoVuelveAExigirLoDeInicio() {
        var f = FiltroDeDetecciones()
        for _ in 0..<5 { _ = f.filtrar([ratonReal], umbral: 0.115, rangoTamano: nil, medir: sinMedida) }
        #expect(f.localizado)
        for _ in 0..<5 { _ = f.filtrar([], umbral: 0.115, rangoTamano: nil, medir: sinMedida) }
        #expect(!f.localizado)
        // Ahora el micrófono ya no cuela como «seguimiento».
        for _ in 0..<10 {
            #expect(f.filtrar([microfono], umbral: 0.115, rangoTamano: nil, medir: sinMedida).deteccion == nil)
        }
    }

    @Test func ignoraLosCandidatosDeUnSitioDescartado() {
        // La funda de los AirPods (0,72) se rechazó; el ratón real (0,59) está en otro sitio.
        var f = FiltroDeDetecciones(minimo: 1, ventana: 1)
        let funda = Candidato(x: 0.7, y: 0.6, ancho: 0.1, alto: 0.1, puntuacion: 0.72)
        let raton = Candidato(x: 0.2, y: 0.5, ancho: 0.15, alto: 0.1, puntuacion: 0.59)
        let r = f.filtrar([funda, raton], umbral: 0.115, rangoTamano: nil, medir: { _ in (0.4, nil) },
                          descartado: { c, _ in c == funda })
        #expect(r.deteccion?.puntuacion == 0.59)
        #expect(r.descartadosPorSitio == 1)
        #expect(r.mejorPuntuacion == 0.72)
    }
}

