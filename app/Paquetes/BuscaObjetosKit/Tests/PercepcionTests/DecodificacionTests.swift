// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only

import CoreML
import CoreVideo
import Nucleo
import Testing
@testable import Percepcion

@Suite("Decodificación de la salida del detector")
struct DecodificacionTests {
    /// Letterbox del sensor del iPhone en vertical (1440 × 1920): hueco de 480 × 640 con margen x de 80.
    let letterbox = Letterbox(ancho: 1440, alto: 1920)

    /// Anclas (cx, cy, w, h, puntuación) en píxeles del cuadrado de 640.
    static let anclas: [[Float]] = [
        [320, 320, 240, 320, 0.80],  // caja centrada: x 0,25 · y 0,25 · 0,5 × 0,5
        [140, 64, 120, 128, 0.30],   // arriba a la izquierda del hueco: x 0 · y 0 · 0,25 × 0,2
        [400, 400, 50, 50, 0.005],   // fondo: por debajo de la puntuación mínima
    ]

    /// Construye la salida [1, 5, n] con el tipo y los strides indicados (Core ML puede devolver
    /// filas con relleno).
    static func salida(tipo: MLMultiArrayDataType, relleno: Int = 0) throws -> MLMultiArray {
        let n = anclas.count, fila = n + relleno
        let m = MLMultiArray(shape: [1, 5, n], dataType: tipo, strides: [5 * fila, fila, 1])
        for (i, a) in anclas.enumerated() {
            for c in 0..<5 { m[[0, NSNumber(value: c), NSNumber(value: i)]] = NSNumber(value: a[c]) }
        }
        return m
    }

    @Test(arguments: [(MLMultiArrayDataType.float32, 0), (.float16, 0), (.float32, 3), (.float16, 5)])
    func decodificaCajasYPuntuaciones(tipo: MLMultiArrayDataType, relleno: Int) throws {
        let c = DetectorYOLOE.decodificar(try Self.salida(tipo: tipo, relleno: relleno), letterbox: letterbox,
                                          puntuacionMinima: 0.01)
        #expect(c.count == 2)
        let tolerancia = tipo == .float16 ? 1e-3 : 1e-6
        #expect(abs(c[0].x - 0.25) < tolerancia && abs(c[0].y - 0.25) < tolerancia)
        #expect(abs(c[0].ancho - 0.5) < tolerancia && abs(c[0].alto - 0.5) < tolerancia)
        #expect(abs(c[0].puntuacion - 0.80) < 1e-3)
        #expect(abs(c[1].x) < tolerancia && abs(c[1].y) < tolerancia)
        #expect(abs(c[1].ancho - 0.25) < tolerancia && abs(c[1].alto - 0.2) < tolerancia)
    }

    @Test func laPuntuacionMinimaDescartaElFondo() throws {
        let todas = DetectorYOLOE.decodificar(try Self.salida(tipo: .float32), letterbox: letterbox,
                                              puntuacionMinima: 0)
        #expect(todas.count == 3)
        let altas = DetectorYOLOE.decodificar(try Self.salida(tipo: .float32), letterbox: letterbox,
                                              puntuacionMinima: 0.5)
        #expect(altas.map(\.puntuacion) == [0.80])
    }
}

@Suite("Profundidad en el centro de la caja")
struct ProfundidadTests {
    /// Mapa DepthFloat32 de 16 × 12 (como el LiDAR, 256 × 192, a menor escala).
    static func mapa(_ valor: (Int, Int) -> Float) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        #expect(CVPixelBufferCreate(nil, 16, 12, kCVPixelFormatType_DepthFloat32, nil, &buffer) == kCVReturnSuccess)
        let b = try #require(buffer)
        CVPixelBufferLockBaseAddress(b, [])
        defer { CVPixelBufferUnlockBaseAddress(b, []) }
        let base = CVPixelBufferGetBaseAddress(b)!
        let fila = CVPixelBufferGetBytesPerRow(b)
        for y in 0..<12 {
            let p = base.advanced(by: y * fila).assumingMemoryBound(to: Float32.self)
            for x in 0..<16 { p[x] = valor(x, y) }
        }
        return b
    }

    @Test func medianaEnUnaVentanaDeCincoPorCinco() throws {
        // Objeto a 0,5 m en el centro y fondo a 2 m; algún píxel sin medida (0) que no cuenta.
        let m = try Self.mapa { x, y in
            if x == 8 && y == 6 { return 0 }
            return abs(x - 8) <= 1 && abs(y - 6) <= 1 ? 0.5 : 2.0
        }
        // 24 valores válidos: 8 a 0,5 m y 16 a 2 m → mediana 2 m (la ventana es mayor que el objeto).
        #expect(Profundidad.mediana(en: (x: 0.5, y: 0.5), mapa: m) == 2.0)
        let lleno = try Self.mapa { x, y in abs(x - 8) <= 2 && abs(y - 6) <= 2 ? 0.5 : 2.0 }
        #expect(Profundidad.mediana(en: (x: 0.5, y: 0.5), mapa: lleno) == 0.5)
    }

    @Test func enLaEsquinaRecortaLaVentana() throws {
        let m = try Self.mapa { x, y in Float(x + y) / 10 }
        // Esquina (0, 0): ventana de 3 × 3 con valores 0 (sin medida) … 0,4 → mediana de 8 válidos.
        let d = try #require(Profundidad.mediana(en: (x: 0, y: 0), mapa: m))
        #expect(abs(d - 0.2) < 1e-6)
    }

    @Test func sinMedidasDevuelveNil() throws {
        #expect(Profundidad.mediana(en: (x: 0.5, y: 0.5), mapa: try Self.mapa { _, _ in 0 }) == nil)
    }
}
