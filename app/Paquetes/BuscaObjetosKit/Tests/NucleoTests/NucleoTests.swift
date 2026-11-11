// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only

import Testing
@testable import Nucleo

@Suite("Patrón háptico (RF-04)")
struct PatronHapticoTests {
    @Test func sinVibracionMasAllaDelMaximo() {
        #expect(PatronHaptico.intervalo(paraDistancia: 1.0, maxima: 1.0) == nil)
        #expect(PatronHaptico.intervalo(paraDistancia: 2.5, maxima: 1.0) == nil)
    }

    @Test func ritmoMaximoPegadoAlObjeto() {
        #expect(PatronHaptico.intervalo(paraDistancia: 0.1, maxima: 1.0) == PatronHaptico.intervaloMinimo)
        #expect(PatronHaptico.intervalo(paraDistancia: 0.3, maxima: 1.0) == PatronHaptico.intervaloMinimo)
    }

    @Test func masCercaVibraMasRapido() throws {
        let distancias: [Float] = [0.35, 0.5, 0.7, 0.9, 0.99]
        let intervalos = try distancias.map { try #require(PatronHaptico.intervalo(paraDistancia: $0, maxima: 1.0)) }
        #expect(intervalos == intervalos.sorted())
        #expect(intervalos.last! <= PatronHaptico.intervaloMaximo)
    }
}

@Suite("Confirmación k de n (RF-16)")
struct ConfirmacionTests {
    @Test func confirmaConTresDeCinco() {
        var c = ConfirmacionKdeN(minimo: 3, ventana: 5)
        #expect(c.registrar(true) == false)
        #expect(c.registrar(false) == false)
        #expect(c.registrar(true) == false)
        #expect(c.registrar(true) == true)
    }

    @Test func noConfirmaSiElFotogramaActualFalla() {
        var c = ConfirmacionKdeN(minimo: 2, ventana: 3)
        c.registrar(true); c.registrar(true)
        #expect(c.registrar(false) == false)
    }

    @Test func olvidaLosFotogramasFueraDeLaVentana() {
        var c = ConfirmacionKdeN(minimo: 3, ventana: 3)
        c.registrar(true); c.registrar(true); c.registrar(false)
        #expect(c.registrar(true) == false)  // ventana: true, false, true
    }

    @Test func reiniciarBorraElHistorial() {
        var c = ConfirmacionKdeN(minimo: 2, ventana: 5)
        c.registrar(true)
        c.reiniciar()
        #expect(c.registrar(true) == false)
    }
}

@Suite("Tamaño físico con LiDAR (RF-16)")
struct TamanoFisicoTests {
    @Test func ladoReal() {
        // 300 px a 1 m con focal de 1500 px → 0,2 m.
        #expect(abs(TamanoFisico.lado(pixeles: 300, distancia: 1, focal: 1500) - 0.2) < 1e-6)
    }

    @Test func plausibilidad() {
        #expect(TamanoFisico.esPlausible(ladoMayor: 0.12, rango: 0.05...0.20))
        #expect(!TamanoFisico.esPlausible(ladoMayor: 0.35, rango: 0.05...0.20))  // portátil ≠ ratón
        #expect(TamanoFisico.esPlausible(ladoMayor: 3, rango: nil))
    }
}

@Suite("Textos hablados")
struct FormatosTests {
    @Test(arguments: [
        (Float(0.42), "40 centímetros"),
        (Float(0.04), "10 centímetros"),
        (Float(1.0), "1,0 metros"),
        (Float(1.55), "1,6 metros"),
        (Float(2.3), "2,3 metros"),
    ])
    func distancia(metros: Float, esperado: String) {
        #expect(Formatos.distanciaHablada(metros) == esperado)
    }

    @Test func direccionPorTercios() {
        #expect(Direccion(xNormalizada: 0.1) == .izquierda)
        #expect(Direccion(xNormalizada: 0.5) == .delante)
        #expect(Direccion(xNormalizada: 0.9) == .derecha)
    }
}
