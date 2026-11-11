// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only

import CoreVideo
import Testing
@testable import Percepcion

@Suite("Preparación de imagen con vImage (AD-05)")
struct PreparadorDeImagenTests {
    /// Fotograma sintético 420f de 1920 × 1440: gris medio con un bloque blanco en la esquina
    /// superior izquierda del sensor (x < 0,25, y < 0,25).
    func fotograma() throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let atributos = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        #expect(CVPixelBufferCreate(nil, 1920, 1440, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                                    atributos, &buffer) == kCVReturnSuccess)
        let b = try #require(buffer)
        CVPixelBufferLockBaseAddress(b, [])
        defer { CVPixelBufferUnlockBaseAddress(b, []) }
        let luma = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self)
        let filaLuma = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        for y in 0..<1440 {
            for x in 0..<1920 {
                luma[y * filaLuma + x] = (x < 480 && y < 360) ? 255 : 60
            }
        }
        let croma = CVPixelBufferGetBaseAddressOfPlane(b, 1)!
        memset(croma, 128, CVPixelBufferGetBytesPerRowOfPlane(b, 1) * 720)
        return b
    }

    func pixel(_ b: CVPixelBuffer, _ x: Int, _ y: Int) -> (b: UInt8, g: UInt8, r: UInt8) {
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let p = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)
        let i = y * CVPixelBufferGetBytesPerRow(b) + x * 4
        return (p[i], p[i + 1], p[i + 2])
    }

    @Test func giraColocaYRellena() throws {
        let preparador = try PreparadorDeImagen()
        let salida = try preparador.preparar(try fotograma())
        #expect(CVPixelBufferGetWidth(salida) == 640)
        #expect(CVPixelBufferGetPixelFormatType(salida) == kCVPixelFormatType_32BGRA)
        // Bandas del letterbox: gris 114.
        #expect(pixel(salida, 10, 320) == (114, 114, 114))
        #expect(pixel(salida, 630, 320) == (114, 114, 114))
        // La esquina superior izquierda del sensor queda arriba a la derecha de la imagen vertical:
        // hueco central de x = 80…560 → el bloque ocupa x ≈ 440…560, y ≈ 0…160.
        #expect(pixel(salida, 540, 40).r > 240)
        // El resto, gris oscuro (Y = 60 sin color).
        let fondo = pixel(salida, 120, 600)
        #expect(fondo.r == fondo.g && fondo.g == fondo.b && abs(Int(fondo.r) - 60) <= 1)
        // Arriba a la izquierda de la imagen vertical no hay bloque.
        #expect(pixel(salida, 100, 40).r < 100)
    }
}
