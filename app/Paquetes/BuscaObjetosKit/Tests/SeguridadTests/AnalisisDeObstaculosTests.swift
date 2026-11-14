// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Nucleo
import Testing
import simd
@testable import Seguridad

/// Escenas sintéticas: mapa de 64 × 48 (como el LiDAR, 256 × 192, a menor escala), cámara a 1,2 m.
@Suite("Monitor de obstáculos: reglas y fallo seguro (RF-06)")
struct AnalisisDeObstaculosTests {
    static let ancho = 64, alto = 48
    static let k = Intrinsecos(fx: 50, fy: 50, cx: 32, cy: 24)
    let analisis = AnalisisDeObstaculos()

    /// Cámara a `altura` m, inclinada `grados` hacia abajo (0 = mirando al frente, hacia −z).
    static func camara(altura: Float = 1.2, grados: Float = 0) -> simd_float4x4 {
        let a = -grados * .pi / 180
        return simd_float4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, cos(a), sin(a), 0),
                                       SIMD4(0, -sin(a), cos(a), 0), SIMD4(0, altura, 0, 1)))
    }

    static func mapa(confianza: UInt8? = 2, _ d: @escaping (Int, Int) -> Float) -> MapaDeProfundidad {
        MapaDeProfundidad(ancho: ancho, alto: alto, profundidad: d,
                          confianza: confianza.map { c in { _, _ in c } })
    }

    /// Profundidad de cada píxel cuando solo se ve un suelo plano a altura 0.
    static func suelo(altura: Float, grados: Float) -> (Int, Int) -> Float {
        let t = grados * .pi / 180
        return { u, v in
            let dy = -(Float(v) - k.cy) / k.fy
            let componenteVertical = cos(t) * dy - sin(t)
            guard componenteVertical < 0 else { return 0 }
            let d = -altura / componenteVertical
            return d < 3 ? d : 0
        }
    }

    func evaluar(_ mapa: MapaDeProfundidad, camara: simd_float4x4 = camara(), suelo: Float? = nil,
                 tipo: String? = "pared") -> (estado: EstadoObstaculo, clasificaciones: Int) {
        var llamadas = 0
        let estado = analisis.evaluar(mapa, intrinsecos: Self.k, camara: camara, alturaSuelo: suelo) { _, _ in
            llamadas += 1
            return tipo
        }
        return (estado, llamadas)
    }

    @Test(arguments: [(Float(0.4), NivelAviso.peligro), (0.8, .precaucion), (2.0, .libre)])
    func paredDelante(distancia: Float, nivel: NivelAviso) throws {
        let (estado, llamadas) = evaluar(Self.mapa { _, _ in distancia })
        #expect(estado.nivel == nivel)
        #expect(abs(try #require(estado.distancia) - distancia) < 0.01)
        #expect(!estado.pegadoACamara)
        // El rayo para clasificar (coste en ARKit) solo se lanza si hay que avisar.
        #expect(llamadas == (nivel == .libre ? 0 : 1))
        #expect(estado.tipo == (nivel == .libre ? nil : "pared"))
    }

    @Test func algoPegadoALaCamaraEsPeligroAunqueLaConfianzaSeaBaja() throws {
        let (estado, _) = evaluar(Self.mapa(confianza: 0) { _, _ in 0.08 })
        #expect(estado.nivel == .peligro)
        #expect(estado.pegadoACamara)
        #expect(abs(try #require(estado.distancia) - 0.08) < 1e-6)
    }

    @Test func pocoPegadoNoBastaParaElFalloSeguro() {
        // Un 10 % de la imagen pegada (dedo en una esquina) y el resto, pared lejana: camino libre.
        let (estado, _) = evaluar(Self.mapa { u, v in u < 16 && v < 20 ? 0.05 : 2.0 })
        #expect(!estado.pegadoACamara)
        #expect(estado.nivel == .libre)
    }

    @Test func sinMedidasNuncaDiceCaminoLibre() {
        #expect(evaluar(Self.mapa { _, _ in 0 }).estado.nivel == .desconocido)
        // Pared a 0,8 m pero con confianza baja en todo el mapa: no se puede afirmar nada.
        #expect(evaluar(Self.mapa(confianza: 0) { _, _ in 0.8 }).estado.nivel == .desconocido)
        // Todo más allá del alcance útil del LiDAR.
        #expect(evaluar(Self.mapa { _, _ in 4.5 }).estado.nivel == .desconocido)
    }

    @Test func sinMapaDeConfianzaSeUsanTodasLasMedidas() {
        #expect(evaluar(Self.mapa(confianza: nil) { _, _ in 0.8 }).estado.nivel == .precaucion)
    }

    @Test func movilApuntandoAlSueloEsDesconocido() throws {
        let (estado, _) = evaluar(Self.mapa(Self.suelo(altura: 1.2, grados: 85)), camara: Self.camara(grados: 85))
        #expect(estado.nivel == .desconocido)
        #expect(try #require(estado.motivo).contains("Levanta"))
    }

    @Test func soloSueloConocidoEsCaminoLibre() {
        let (estado, llamadas) = evaluar(Self.mapa(Self.suelo(altura: 1.2, grados: 45)),
                                         camara: Self.camara(grados: 45), suelo: 0)
        #expect(estado.nivel == .libre)
        #expect(estado.distancia == nil)
        #expect(llamadas == 0)
    }

    @Test func ignoraLoQueEstaFueraDelPasillo() {
        // Obstáculo a 0,9 m solo en los laterales de la imagen: x = (u − 32) × 0,9 / 50, y con
        // |u − 32| > 20 queda a más de 0,36 m del eje, fuera del pasillo de ±0,35 m.
        let fuera = evaluar(Self.mapa { u, _ in abs(u - 32) > 20 ? 0.9 : 0 })
        #expect(fuera.estado.nivel == .libre)
        #expect(fuera.estado.distancia == nil)
        // Control: si invade el pasillo (|u − 32| > 10 → desde 0,18 m del eje), sí avisa.
        #expect(evaluar(Self.mapa { u, _ in abs(u - 32) > 10 ? 0.9 : 0 }).estado.nivel == .precaucion)
    }

    @Test func elTechoNoEsUnObstaculo() {
        // Franja superior del mapa (v < 8) a 0,6 m y el resto a 2,9 m. Mirando al frente, la franja
        // está a la altura del pecho y avisa; con el móvil inclinado 40° hacia arriba queda más de
        // 0,30 m por encima de la cámara (techo, lámparas) y se ignora.
        let escena = Self.mapa { _, v in v < 8 ? 0.6 : 2.9 }
        #expect(evaluar(escena).estado.nivel == .precaucion)
        #expect(evaluar(escena, camara: Self.camara(grados: -40)).estado.nivel == .libre)
    }

    @Test func pixelesSueltosNoCambianLaDistancia() throws {
        // Diez muestras con ruido a 0,2 m sobre una pared a 0,8 m: el percentil 5 las ignora.
        let (estado, _) = evaluar(Self.mapa { u, v in v == 0 && u < 20 ? 0.2 : 0.8 })
        #expect(estado.nivel == .precaucion)
        #expect(abs(try #require(estado.distancia) - 0.8) < 0.01)
    }

    /// RF-18 (D10): el estado dice hasta qué altura sube el obstáculo más cercano.
    @Test func mideHastaDondeSubeElObstaculo() throws {
        // Pared a 0,4 m que llena la imagen: sube unos 0,19 m por encima de la cámara (1,2 m).
        let pared = try #require(evaluar(Self.mapa { _, _ in 0.4 }).estado.alturaCima)
        #expect(pared > 1.30 && pared < 1.40)
        // Mueble bajo: solo ocupa la mitad inferior de la imagen, así que no pasa de la cámara.
        let bajo = evaluar(Self.mapa { _, v in v >= 24 ? 0.4 : 2.9 }).estado
        #expect(bajo.nivel == .peligro)
        let cima = try #require(bajo.alturaCima)
        #expect(cima > 1.10 && cima <= 1.201)
        // Lo que hay más de 10 cm por detrás del obstáculo no cuenta en su altura.
        let conFondo = try #require(evaluar(Self.mapa { _, v in v >= 24 ? 0.4 : 0.9 }).estado.alturaCima)
        #expect(abs(conFondo - cima) < 0.01)
        // Sin obstáculo que avisar, o con algo pegado a la cámara, no hay altura.
        #expect(evaluar(Self.mapa { _, _ in 2.0 }).estado.alturaCima == nil)
        #expect(evaluar(Self.mapa(confianza: 0) { _, _ in 0.08 }).estado.alturaCima == nil)
    }

    @Test func umbralesConfigurables() {
        let estricto = AnalisisDeObstaculos(distanciaPrecaucion: 2.5, distanciaPeligro: 1.0)
        let estado = estricto.evaluar(Self.mapa { _, _ in 0.8 }, intrinsecos: Self.k, camara: Self.camara(),
                                      alturaSuelo: nil) { _, _ in nil }
        #expect(estado.nivel == .peligro)
        #expect(estado.tipo == nil)
    }

    @Test func alturaDelSuelo() {
        typealias A = AnalisisDeObstaculos
        #expect(A.alturaSuelo(actual: nil, planos: []) == nil)
        // Sin clasificar, el plano horizontal más bajo (la mesa a 0,7 no lo sustituye).
        #expect(A.alturaSuelo(actual: nil, planos: [(0.7, false), (-0.1, false), (0.4, false)]) == -0.1)
        #expect(A.alturaSuelo(actual: -0.1, planos: [(0.7, false)]) == -0.1)
        // Un plano clasificado como suelo más bajo que el actual lo sustituye.
        #expect(A.alturaSuelo(actual: 0.2, planos: [(0.0, true)]) == 0.0)
    }
}
