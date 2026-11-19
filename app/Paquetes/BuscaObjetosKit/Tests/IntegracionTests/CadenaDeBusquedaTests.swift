// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Pruebas de integración de la cadena de búsqueda con los modelos reales (Q01): diccionario →
// tokenizador CLIP → codificador MobileCLIP2-B (Core ML) → detector YOLOE-26 L (Core ML) con
// preparación de imagen vImage, decodificación y confirmación k de n. Usan los ficheros que no se
// versionan (modelos generados por modelos/preparar_app.py y fotos COCO de datos/coco_lvis, tarea
// T01); si faltan, la suite se omite (aparece como «skipped», no como superada).
// En el simulador Core ML se ejecuta en CPU: comprueba la corrección, no la latencia (eso es V01).

import CoreGraphics
import CoreML
import CoreVideo
import Foundation
import ImageIO
import Nucleo
import Testing
import simd
@testable import Consulta
@testable import Percepcion

enum Recursos {
    /// Raíz del repositorio a partir de la ruta de este fichero (el simulador lee el disco del Mac).
    static let raiz = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let generado = raiz.appendingPathComponent("app/BuscaObjetos/Generado")
    static let detector = generado.appendingPathComponent("DetectorYOLOE26L.mlpackage")
    static let codificador = generado.appendingPathComponent("CodificadorMobileCLIP2B.mlpackage")
    static let consultas = generado.appendingPathComponent("consultas.json")
    static let coco = raiz.appendingPathComponent("datos/coco_lvis/imagenes")

    static func existe(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    static var modelos: Bool { existe(detector) && existe(codificador) && existe(consultas) }
    static var fotos: Bool { Caso.todos.allSatisfy { existe(coco.appendingPathComponent($0.foto)) } }

    /// Solo CPU: en el simulador la GPU emulada devuelve salidas a cero con estos modelos (medido
    /// el 2026-11-12 con iOS 27 en Xcode); en el dispositivo la app usa sus unidades por defecto.
    static let unidades: MLComputeUnits = .cpuOnly

    static func compilar(_ url: URL) async throws -> URL { try await MLModel.compileModel(at: url) }

    static func diccionario() throws -> DiccionarioDeConsultas {
        try DiccionarioDeConsultas(json: Data(contentsOf: consultas))
    }
}

/// Foto vertical 3:4 de la partición de evaluación de T01 con una sola instancia grande del objeto
/// (estado P, exhaustivo) y su caja anotada en píxeles [x, y, ancho, alto].
struct Caso: CustomTestStringConvertible, Sendable {
    let objeto: String
    let foto: String
    let tamano: (ancho: Double, alto: Double)
    let caja: [Double]

    var testDescription: String { objeto }

    static let todos = [
        Caso(objeto: "taza", foto: "train2017/000000506955.jpg", tamano: (480, 640), caja: [206.1, 269.3, 242.7, 284.3]),
        Caso(objeto: "botella", foto: "train2017/000000204502.jpg", tamano: (480, 640), caja: [45.4, 19.0, 155.5, 568.4]),
        Caso(objeto: "portatil", foto: "val2017/000000294162.jpg", tamano: (480, 640), caja: [48.7, 74.6, 342.2, 380.9]),
        Caso(objeto: "raton", foto: "train2017/000000193798.jpg", tamano: (478, 640), caja: [178.4, 327.5, 250.2, 264.5]),
    ]

    /// Caja anotada normalizada en la imagen vertical.
    var cajaNormalizada: (x: Double, y: Double, ancho: Double, alto: Double) {
        (caja[0] / tamano.ancho, caja[1] / tamano.alto, caja[2] / tamano.ancho, caja[3] / tamano.alto)
    }
}

enum Fotograma {
    /// Simula `ARFrame.capturedImage`: la foto vertical se escala a 1440 × 1920 y se gira 90° en
    /// sentido antihorario hasta el sensor horizontal de 1920 × 1440 en YCbCr 4:2:0 (420f, BT.601
    /// de rango completo). Es la inversa de lo que hace `PreparadorDeImagen`.
    static func desde(_ url: URL) throws -> CVPixelBuffer {
        let fuente = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let imagen = try #require(CGImageSourceCreateImageAtIndex(fuente, 0, nil))
        let (anchoR, altoR) = (1440, 1920)
        var rgba = [UInt8](repeating: 0, count: anchoR * altoR * 4)
        let contexto = try #require(CGContext(
            data: &rgba, width: anchoR, height: altoR, bitsPerComponent: 8, bytesPerRow: anchoR * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        contexto.interpolationQuality = .high
        contexto.draw(imagen, in: CGRect(x: 0, y: 0, width: anchoR, height: altoR))

        let (anchoS, altoS) = (1920, 1440)
        var buffer: CVPixelBuffer?
        let atributos = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        #expect(CVPixelBufferCreate(nil, anchoS, altoS, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                                    atributos, &buffer) == kCVReturnSuccess)
        let b = try #require(buffer)
        CVPixelBufferLockBaseAddress(b, [])
        defer { CVPixelBufferUnlockBaseAddress(b, []) }
        let luma = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self)
        let croma = CVPixelBufferGetBaseAddressOfPlane(b, 1)!.assumingMemoryBound(to: UInt8.self)
        let filaY = CVPixelBufferGetBytesPerRowOfPlane(b, 0), filaC = CVPixelBufferGetBytesPerRowOfPlane(b, 1)
        // Sensor (xs, ys) ↔ vertical (x = ancho − 1 − ys, y = xs): la inversa de Orientacion.retratoASensor.
        for ys in 0..<altoS {
            for xs in 0..<anchoS {
                let i = (xs * anchoR + (anchoR - 1 - ys)) * 4
                let r = Float(rgba[i]), g = Float(rgba[i + 1]), bl = Float(rgba[i + 2])
                luma[ys * filaY + xs] = UInt8(max(0, min(255, (0.299 * r + 0.587 * g + 0.114 * bl).rounded())))
                if ys % 2 == 0 && xs % 2 == 0 {
                    let cb = 128 - 0.168736 * r - 0.331264 * g + 0.5 * bl
                    let cr = 128 + 0.5 * r - 0.418688 * g - 0.081312 * bl
                    croma[(ys / 2) * filaC + xs] = UInt8(max(0, min(255, cb.rounded())))
                    croma[(ys / 2) * filaC + xs + 1] = UInt8(max(0, min(255, cr.rounded())))
                }
            }
        }
        return b
    }
}

func iou(_ a: (x: Double, y: Double, ancho: Double, alto: Double),
         _ b: (x: Double, y: Double, ancho: Double, alto: Double)) -> Double {
    let ix = max(0, min(a.x + a.ancho, b.x + b.ancho) - max(a.x, b.x))
    let iy = max(0, min(a.y + a.alto, b.y + b.alto) - max(a.y, b.y))
    let inter = ix * iy
    return inter / (a.ancho * a.alto + b.ancho * b.alto - inter)
}

@Suite("Integración: cadena de búsqueda con los modelos reales",
       .enabled(if: Recursos.modelos, "Faltan los modelos de app/BuscaObjetos/Generado (modelos/preparar_app.py)"),
       .serialized)
struct CadenaDeBusquedaTests {
    @Test func elDiccionarioCoincideConElCodificador() async throws {
        // Los vectores precalculados en Python (PyTorch) y los del codificador Core ML de la app deben
        // ser el mismo espacio: si alguien regenera uno sin el otro, el detector recibiría vectores
        // ajenos. Se recorren los 145 objetos de objetos.csv; los que tienen varias formulaciones
        // («mug|cup») llevan su promedio, como en generar_diccionario.py (D03).
        let modelo = try CodificadorMobileCLIP(url: try await Recursos.compilar(Recursos.codificador),
                                               tokenizador: try TokenizadorCLIP(), unidades: Recursos.unidades)
        let porId = Dictionary(uniqueKeysWithValues: try Recursos.diccionario().entradas.compactMap { e in
            e.id.map { ($0, e) }
        })
        let csv = try String(contentsOf: Recursos.raiz.appendingPathComponent("modelos/diccionario/objetos.csv"),
                             encoding: .utf8)
        var revisados = 0
        var fallos: [String] = []
        for linea in csv.split(separator: "\n").dropFirst() where !linea.isEmpty {
            let campos = linea.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
            guard let e = porId[campos[0]] else { fallos.append("\(campos[0]): no está en consultas.json"); continue }
            var suma = [Float](repeating: 0, count: e.vector.count)
            for formulacion in campos[3].split(separator: "|") {
                for (i, x) in try modelo.vector(para: String(formulacion)).enumerated() { suma[i] += x }
            }
            let c = VectorDeTexto.coseno(suma, e.vector)
            // D05 midió un coseno mínimo de 0,9996 en el Mac con Core ML pal8 frente a PyTorch.
            if c < 0.999 { fallos.append("\(campos[0]): coseno \(c)") }
            revisados += 1
        }
        #expect(revisados >= 100)
        #expect(fallos.isEmpty, "\(fallos.count) objetos:\n\(fallos.prefix(10).joined(separator: "\n"))")
    }

    /// Umbral común previo a la calibración (D03), con el que se eligieron las fotos de la prueba.
    static let umbralDeLaPrueba: Float = 0.2  // inicio 0,30: la taza de su foto puntúa 0,37

    @Test(.enabled(if: Recursos.fotos, "Faltan las fotos COCO de datos/coco_lvis (tarea T01)"),
          arguments: Caso.todos)
    func encuentraElObjetoEnUnaFotoReal(caso: Caso) async throws {
        let diccionario = try Recursos.diccionario()
        let entrada = try #require(diccionario.entradas.first { $0.id == caso.objeto })
        // Umbral fijo: esta prueba comprueba la cadena (vector, preparación, decodificación, k de n),
        // no la calibración. Con los umbrales de D04 un objeto real puede quedar por debajo (la taza de
        // esta foto puntúa 0,37 y su umbral es 0,565): eso lo mide V02 sobre la partición de evaluación.
        let umbral = Self.umbralDeLaPrueba
        let detector = try DetectorYOLOE(url: try await Recursos.compilar(Recursos.detector), unidades: Recursos.unidades)
        detector.fijar(ConsultaDeObjeto(nombre: entrada.es[0], textoIngles: entrada.en, vector: entrada.vector,
                                        umbral: umbral, rangoTamano: nil))
        let imagen = try Fotograma.desde(Recursos.coco.appendingPathComponent(caso.foto))
        let k = simd_float3x3(diagonal: SIMD3(1600, 1600, 1))

        // Localizar exige 5 de 8 fotogramas con 1,5 × umbral (histéresis, 2026-11-19): los cuatro
        // primeros fotogramas aún no confirman aunque el objeto esté.
        var resultados: [ResultadoDeteccion] = []
        for _ in 0..<5 {
            resultados.append(await detector.detectar(imagen: imagen, profundidad: nil, intrinsecos: k))
        }
        #expect(resultados.prefix(4).allSatisfy { $0.filtro.deteccion == nil })
        #expect(resultados[0].filtro.mejorPuntuacion >= umbral * 1.5,
                "mejor puntuación \(resultados[0].filtro.mejorPuntuacion) < umbral de inicio \(umbral * 1.5)")
        let d = try #require(resultados[4].filtro.deteccion, "no confirma \(caso.objeto)")
        let solape = iou((d.x, d.y, d.ancho, d.alto), caso.cajaNormalizada)
        #expect(solape >= 0.5, "IoU \(solape) con la caja anotada; puntuación \(d.puntuacion)")
        #expect(d.distancia == nil)  // sin mapa de profundidad no hay distancia ni filtro de tamaño
    }

    @Test(.enabled(if: Recursos.fotos, "Faltan las fotos COCO de datos/coco_lvis (tarea T01)"),
          arguments: ["mochila", "botella"])
    func noConfirmaObjetosAusentes(objeto: String) async throws {
        // En la foto del ratón COCO marca la mochila y la botella como ausentes (estado N verificado
        // en T01): ningún fotograma de cinco debe confirmarlas.
        let entrada = try #require(try Recursos.diccionario().entradas.first { $0.id == objeto })
        let detector = try DetectorYOLOE(url: try await Recursos.compilar(Recursos.detector), unidades: Recursos.unidades)
        detector.fijar(ConsultaDeObjeto(nombre: entrada.es[0], textoIngles: entrada.en, vector: entrada.vector,
                                        umbral: entrada.umbral, rangoTamano: nil))
        let imagen = try Fotograma.desde(Recursos.coco.appendingPathComponent(Caso.todos[3].foto))
        var confirmadas = 0
        var mejor: Float = 0
        for _ in 0..<5 {
            let r = await detector.detectar(imagen: imagen, profundidad: nil,
                                            intrinsecos: simd_float3x3(diagonal: SIMD3(1600, 1600, 1)))
            if r.filtro.deteccion != nil { confirmadas += 1 }
            mejor = max(mejor, r.filtro.mejorPuntuacion)
        }
        #expect(confirmadas == 0, "mejor puntuación \(mejor) con umbral \(entrada.umbral)")
    }
}
