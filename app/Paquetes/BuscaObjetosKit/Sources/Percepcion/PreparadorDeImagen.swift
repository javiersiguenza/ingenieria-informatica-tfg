// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Fotograma de ARKit (YCbCr 4:2:0 de rango completo, 1920 × 1440, en horizontal) → imagen BGRA de
// 640 × 640 en vertical con letterbox gris, lista para el detector. Con vImage en lugar de Vision
// (AD-05): en T03 Vision duplicó el coste en el iPhone. Para ahorrar trabajo se reduce primero (cada
// plano por separado), luego se convierte a color y por último se gira 90° directamente dentro del
// cuadrado de salida. Los búferes se reservan una vez y se reutilizan (un fotograma cada vez).

import Accelerate
import CoreVideo
import Nucleo

public enum ErrorPreparacion: Error {
    case formatoNoSoportado(OSType)
    case vImage(vImage_Error)
    case reserva
}

public final class PreparadorDeImagen {
    public let lado: Int
    /// Último letterbox aplicado (depende del tamaño del fotograma).
    public private(set) var letterbox: Letterbox?

    private var conversion = vImage_YpCbCrToARGB()
    private var salida: CVPixelBuffer?
    private var lumaReducida = vImage_Buffer()
    private var cromaReducida = vImage_Buffer()
    private var colorReducido = vImage_Buffer()
    private var tamanoPreparado: (Int, Int) = (0, 0)

    public init(lado: Int = 640) throws {
        self.lado = lado
        // ARKit entrega YCbCr de rango completo (420f) con la matriz ITU-R BT.601.
        var rango = vImage_YpCbCrPixelRange(Yp_bias: 0, CbCr_bias: 128, YpRangeMax: 255, CbCrRangeMax: 255,
                                            YpMax: 255, YpMin: 0, CbCrMax: 255, CbCrMin: 0)
        let error = vImageConvert_YpCbCrToARGB_GenerateConversion(
            kvImage_YpCbCrToARGBMatrix_ITU_R_601_4, &rango, &conversion,
            kvImage420Yp8_CbCr8, kvImageARGB8888, vImage_Flags(kvImageNoFlags))
        guard error == kvImageNoError else { throw ErrorPreparacion.vImage(error) }
    }

    deinit {
        free(lumaReducida.data)
        free(cromaReducida.data)
        free(colorReducido.data)
    }

    /// Devuelve un CVPixelBuffer BGRA de `lado` × `lado` (reutilizado: válido hasta la siguiente llamada).
    public func preparar(_ imagen: CVPixelBuffer) throws -> CVPixelBuffer {
        let formato = CVPixelBufferGetPixelFormatType(imagen)
        guard formato == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange else {
            throw ErrorPreparacion.formatoNoSoportado(formato)
        }
        let anchoSensor = CVPixelBufferGetWidthOfPlane(imagen, 0)
        let altoSensor = CVPixelBufferGetHeightOfPlane(imagen, 0)
        try reservarSiHaceFalta(anchoSensor: anchoSensor, altoSensor: altoSensor)
        guard let salida, let letterbox else { throw ErrorPreparacion.reserva }

        CVPixelBufferLockBaseAddress(imagen, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(imagen, .readOnly) }
        var luma = vImage_Buffer(data: CVPixelBufferGetBaseAddressOfPlane(imagen, 0),
                                 height: vImagePixelCount(altoSensor), width: vImagePixelCount(anchoSensor),
                                 rowBytes: CVPixelBufferGetBytesPerRowOfPlane(imagen, 0))
        var croma = vImage_Buffer(data: CVPixelBufferGetBaseAddressOfPlane(imagen, 1),
                                  height: vImagePixelCount(CVPixelBufferGetHeightOfPlane(imagen, 1)),
                                  width: vImagePixelCount(CVPixelBufferGetWidthOfPlane(imagen, 1)),
                                  rowBytes: CVPixelBufferGetBytesPerRowOfPlane(imagen, 1))

        // 1. Reducir cada plano (en horizontal: el ancho reducido es el alto del letterbox).
        try comprobar(vImageScale_Planar8(&luma, &lumaReducida, nil, vImage_Flags(kvImageNoFlags)))
        try comprobar(vImageScale_CbCr8(&croma, &cromaReducida, nil, vImage_Flags(kvImageNoFlags)))
        // 2. YCbCr → color. ARGB con el orden permutado a BGRA, que es lo que espera el CVPixelBuffer.
        var orden: [UInt8] = [3, 2, 1, 0]
        try comprobar(vImageConvert_420Yp8_CbCr8ToARGB8888(&lumaReducida, &cromaReducida, &colorReducido,
                                                           &conversion, &orden, 255,
                                                           vImage_Flags(kvImageNoFlags)))
        // 3. Girar 90° en sentido horario escribiendo directamente en el hueco central del cuadrado.
        CVPixelBufferLockBaseAddress(salida, [])
        defer { CVPixelBufferUnlockBaseAddress(salida, []) }
        let filaSalida = CVPixelBufferGetBytesPerRow(salida)
        let base = CVPixelBufferGetBaseAddress(salida)!
            .advanced(by: letterbox.margenY * filaSalida + letterbox.margenX * 4)
        var destino = vImage_Buffer(data: base, height: vImagePixelCount(letterbox.altoEscalado),
                                    width: vImagePixelCount(letterbox.anchoEscalado), rowBytes: filaSalida)
        var fondo: [UInt8] = [114, 114, 114, 255]
        try comprobar(vImageRotate90_ARGB8888(&colorReducido, &destino, UInt8(kRotate90DegreesClockwise),
                                              &fondo, vImage_Flags(kvImageNoFlags)))
        return salida
    }

    private func reservarSiHaceFalta(anchoSensor: Int, altoSensor: Int) throws {
        guard tamanoPreparado != (anchoSensor, altoSensor) else { return }
        // La imagen vertical mide altoSensor × anchoSensor.
        let caja = Letterbox(ancho: altoSensor, alto: anchoSensor, lado: lado)
        let anchoReducido = caja.altoEscalado, altoReducido = caja.anchoEscalado  // aún en horizontal

        free(lumaReducida.data); free(cromaReducida.data); free(colorReducido.data)
        try comprobar(vImageBuffer_Init(&lumaReducida, vImagePixelCount(altoReducido),
                                        vImagePixelCount(anchoReducido), 8, vImage_Flags(kvImageNoFlags)))
        try comprobar(vImageBuffer_Init(&cromaReducida, vImagePixelCount(altoReducido / 2),
                                        vImagePixelCount(anchoReducido / 2), 16, vImage_Flags(kvImageNoFlags)))
        try comprobar(vImageBuffer_Init(&colorReducido, vImagePixelCount(altoReducido),
                                        vImagePixelCount(anchoReducido), 32, vImage_Flags(kvImageNoFlags)))

        var nuevo: CVPixelBuffer?
        let atributos = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        guard CVPixelBufferCreate(kCFAllocatorDefault, lado, lado, kCVPixelFormatType_32BGRA, atributos,
                                  &nuevo) == kCVReturnSuccess, let nuevo else { throw ErrorPreparacion.reserva }
        // Relleno gris (114) una sola vez: las bandas del letterbox no se vuelven a escribir.
        CVPixelBufferLockBaseAddress(nuevo, [])
        memset(CVPixelBufferGetBaseAddress(nuevo)!, 114, CVPixelBufferGetDataSize(nuevo))
        CVPixelBufferUnlockBaseAddress(nuevo, [])

        salida = nuevo
        letterbox = caja
        tamanoPreparado = (anchoSensor, altoSensor)
    }

    private func comprobar(_ error: vImage_Error) throws {
        guard error == kvImageNoError else { throw ErrorPreparacion.vImage(error) }
    }
}
