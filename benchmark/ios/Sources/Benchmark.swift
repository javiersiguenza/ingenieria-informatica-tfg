// SPDX-License-Identifier: AGPL-3.0-only
// Benchmark de detectores en el dispositivo (tarea T03).
// Proyecto desarrollado como parte del Trabajo de Fin de Estudios del
// Grado en Ingeniería Informática de UNIR.
//
// Para cada modelo Core ML del bundle y cada unidad de cómputo mide:
//   - carga: tiempo de MLModel(contentsOf:configuration:) (incluye la especialización para el
//     Neural Engine la primera vez que se carga en el dispositivo);
//   - primera inferencia;
//   - N inferencias tras un calentamiento (mediana, p90, media, mínimo), con
//     MLModel.prediction sobre una imagen 640x640 ya preparada (solo el modelo);
//   - con computeUnits = .all, además la ruta que usa la app: Vision (VNCoreMLRequest) con un
//     fotograma de 1920x1440 en YCbCr como el de ARKit, incluido el reescalado a 640x640.
// La entrada es sintética (degradado y vector de texto fijo): la latencia de estas redes no
// depende del contenido de la imagen, y así la app no lleva fotos.

import CoreML
import CoreVideo
import Foundation
import UIKit
import Vision

struct Medida: Codable, Identifiable {
    var id: String { "\(modelo)-\(unidades)-\(ruta)" }
    let modelo: String
    let unidades: String
    let ruta: String          // "modelo" (MLModel.prediction) o "vision" (fotograma ARKit + Vision)
    let cargaMs: Double
    let primeraMs: Double
    let medianaMs: Double
    let p90Ms: Double
    let mediaMs: Double
    let minimoMs: Double
    let repeticiones: Int
    let estadoTermicoFinal: String
}

struct Informe: Codable {
    let dispositivo: String
    let sistema: String
    let fecha: String
    let repeticiones: Int
    let calentamiento: Int
    var orden: String? = nil
    var pausaS: Int? = nil
    var estadoTermicoInicial: String? = nil
    var medidas: [Medida]
}

enum Unidades: String, CaseIterable {
    case todas = "all", neuralEngine = "cpuAndNeuralEngine", gpu = "cpuAndGPU"
    var valor: MLComputeUnits {
        switch self {
        case .todas: return .all
        case .neuralEngine: return .cpuAndNeuralEngine
        case .gpu: return .cpuAndGPU
        }
    }
}

@MainActor
final class Benchmark: ObservableObject {
    @Published var medidas: [Medida] = []
    @Published var estado = "Listo"
    @Published var ejecutando = false
    @Published var urlInforme: URL?

    // Argumentos de arranque opcionales: -reps 5 -solo yoloe-26s -autorun YES
    // -inverso YES (recorre los modelos al revés: con dos pasadas, una en cada sentido, el
    // calentamiento del dispositivo no favorece siempre a los primeros) -pausa 10 (s entre series)
    let repeticiones = UserDefaults.standard.integer(forKey: "reps") > 0 ? UserDefaults.standard.integer(forKey: "reps") : 100
    let calentamiento = 10
    let soloModelo = UserDefaults.standard.string(forKey: "solo")
    /// -modelos a,b,c: lista explícita (D02 la usa para las variantes comprimidas de YOLOE-26 L).
    let listaModelos = UserDefaults.standard.string(forKey: "modelos")?.split(separator: ",").map(String.init)
    var autoejecutar: Bool { UserDefaults.standard.bool(forKey: "autorun") }

    static let modelos = [
        "yolov8s-worldv2", "yolov8m-worldv2", "yolov8l-worldv2",
        "yoloe-11s", "yoloe-11m", "yoloe-11l",
        "yoloe-26s", "yoloe-26m", "yoloe-26l",
    ]

    func ejecutar() {
        guard !ejecutando else { return }
        ejecutando = true
        medidas = []
        UIApplication.shared.isIdleTimerDisabled = true
        let reps = repeticiones, warm = calentamiento
        let inverso = UserDefaults.standard.bool(forKey: "inverso")
        let pausa = UserDefaults.standard.integer(forKey: "pausa") > 0 ? UserDefaults.standard.integer(forKey: "pausa") : 2
        let base = listaModelos ?? Self.modelos
        let modelos = soloModelo.map { [$0] } ?? (inverso ? base.reversed() : base)
        Task.detached(priority: .userInitiated) {
            var informe = Informe(dispositivo: Self.identificadorDispositivo(),
                                  sistema: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
                                  fecha: ISO8601DateFormatter().string(from: Date()),
                                  repeticiones: reps, calentamiento: warm,
                                  orden: inverso ? "inverso" : "directo", pausaS: pausa,
                                  estadoTermicoInicial: Self.estadoTermico(), medidas: [])
            for nombre in modelos {
                guard let url = Bundle.main.url(forResource: nombre, withExtension: "mlmodelc") else {
                    await self.actualizar("Falta \(nombre) en el bundle"); continue
                }
                for unidades in Unidades.allCases {
                    await self.actualizar("\(nombre) · \(unidades.rawValue)")
                    do {
                        let m = try Self.medirModelo(nombre: nombre, url: url, unidades: unidades, reps: reps, warm: warm)
                        informe.medidas.append(m)
                        await self.anadir(m)
                        if unidades == .todas {
                            await self.actualizar("\(nombre) · Vision")
                            let v = try Self.medirVision(nombre: nombre, url: url, reps: reps, warm: warm)
                            informe.medidas.append(v)
                            await self.anadir(v)
                        }
                    } catch {
                        await self.actualizar("Error en \(nombre): \(error.localizedDescription)")
                    }
                    try? await Task.sleep(nanoseconds: UInt64(pausa) * 1_000_000_000)  // respiro térmico entre series
                }
            }
            let url = Self.guardar(informe)
            await self.terminar(url)
        }
    }

    private func actualizar(_ texto: String) { estado = texto }
    private func anadir(_ m: Medida) { medidas.append(m) }
    private func terminar(_ url: URL?) {
        urlInforme = url
        estado = url == nil ? "Terminado (no se pudo guardar el JSON)" : "Terminado: \(url!.lastPathComponent)"
        ejecutando = false
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: - Medición

    nonisolated static func medirModelo(nombre: String, url: URL, unidades: Unidades, reps: Int, warm: Int) throws -> Medida {
        let config = MLModelConfiguration()
        config.computeUnits = unidades.valor
        let t0 = CFAbsoluteTimeGetCurrent()
        let modelo = try MLModel(contentsOf: url, configuration: config)
        let carga = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        let entrada = try entradaSintetica()
        let opciones = MLPredictionOptions()

        let t1 = CFAbsoluteTimeGetCurrent()
        _ = try modelo.prediction(from: entrada, options: opciones)
        let primera = (CFAbsoluteTimeGetCurrent() - t1) * 1000
        for _ in 0..<warm { _ = try modelo.prediction(from: entrada, options: opciones) }
        var tiempos: [Double] = []
        for _ in 0..<reps {
            let t = CFAbsoluteTimeGetCurrent()
            _ = try modelo.prediction(from: entrada, options: opciones)
            tiempos.append((CFAbsoluteTimeGetCurrent() - t) * 1000)
        }
        return resumen(nombre, unidades.rawValue, "modelo", carga, primera, tiempos)
    }

    nonisolated static func medirVision(nombre: String, url: URL, reps: Int, warm: Int) throws -> Medida {
        let config = MLModelConfiguration()
        config.computeUnits = .all
        let t0 = CFAbsoluteTimeGetCurrent()
        let ml = try MLModel(contentsOf: url, configuration: config)
        let vision = try VNCoreMLModel(for: ml)
        vision.inputImageFeatureName = "imagen"
        vision.featureProvider = try MLDictionaryFeatureProvider(dictionary: ["texto": MLFeatureValue(multiArray: vectorTexto())])
        let carga = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        let fotograma = try fotogramaARKit()
        func pasada() throws {
            let peticion = VNCoreMLRequest(model: vision)
            peticion.imageCropAndScaleOption = .scaleFit  // letterbox, como la app
            try VNImageRequestHandler(cvPixelBuffer: fotograma, orientation: .right).perform([peticion])
        }
        let t1 = CFAbsoluteTimeGetCurrent()
        try pasada()
        let primera = (CFAbsoluteTimeGetCurrent() - t1) * 1000
        for _ in 0..<warm { try pasada() }
        var tiempos: [Double] = []
        for _ in 0..<reps {
            let t = CFAbsoluteTimeGetCurrent()
            try pasada()
            tiempos.append((CFAbsoluteTimeGetCurrent() - t) * 1000)
        }
        return resumen(nombre, "all", "vision", carga, primera, tiempos)
    }

    nonisolated static func resumen(_ modelo: String, _ unidades: String, _ ruta: String,
                                    _ carga: Double, _ primera: Double, _ tiempos: [Double]) -> Medida {
        let ordenados = tiempos.sorted()
        func r(_ x: Double) -> Double { (x * 100).rounded() / 100 }
        return Medida(modelo: modelo, unidades: unidades, ruta: ruta,
                      cargaMs: r(carga), primeraMs: r(primera),
                      medianaMs: r(ordenados[ordenados.count / 2]),
                      p90Ms: r(ordenados[Int(Double(ordenados.count - 1) * 0.9)]),
                      mediaMs: r(tiempos.reduce(0, +) / Double(tiempos.count)),
                      minimoMs: r(ordenados.first ?? 0),
                      repeticiones: tiempos.count,
                      estadoTermicoFinal: estadoTermico())
    }

    // MARK: - Entradas sintéticas

    nonisolated static func vectorTexto() throws -> MLMultiArray {
        let v = try MLMultiArray(shape: [1, 1, 512], dataType: .float32)
        var suma: Float = 0
        for i in 0..<512 { let x = sin(Float(i) * 0.37); v[i] = NSNumber(value: x); suma += x * x }
        let norma = sqrt(suma)
        for i in 0..<512 { v[i] = NSNumber(value: v[i].floatValue / norma) }
        return v
    }

    nonisolated static func entradaSintetica() throws -> MLFeatureProvider {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 640, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard let imagen = buffer else { throw NSError(domain: "Benchmark", code: 1) }
        CVPixelBufferLockBaseAddress(imagen, [])
        let base = CVPixelBufferGetBaseAddress(imagen)!.assumingMemoryBound(to: UInt8.self)
        let fila = CVPixelBufferGetBytesPerRow(imagen)
        for y in 0..<640 { for x in 0..<640 {
            let p = base + y * fila + x * 4
            p[0] = UInt8(x % 256); p[1] = UInt8(y % 256); p[2] = UInt8((x + y) % 256); p[3] = 255
        } }
        CVPixelBufferUnlockBaseAddress(imagen, [])
        return try MLDictionaryFeatureProvider(dictionary: [
            "imagen": MLFeatureValue(pixelBuffer: imagen),
            "texto": MLFeatureValue(multiArray: vectorTexto()),
        ])
    }

    /// Fotograma como el capturedImage de ARKit: 1920x1440, YCbCr 4:2:0 bi-planar de rango completo.
    nonisolated static func fotogramaARKit() throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1920, 1440, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard let f = buffer else { throw NSError(domain: "Benchmark", code: 2) }
        CVPixelBufferLockBaseAddress(f, [])
        for plano in 0..<CVPixelBufferGetPlaneCount(f) {
            let base = CVPixelBufferGetBaseAddressOfPlane(f, plano)!.assumingMemoryBound(to: UInt8.self)
            let fila = CVPixelBufferGetBytesPerRowOfPlane(f, plano)
            let alto = CVPixelBufferGetHeightOfPlane(f, plano)
            for y in 0..<alto { for x in 0..<fila { base[y * fila + x] = UInt8((x + y) % 256) } }
        }
        CVPixelBufferUnlockBaseAddress(f, [])
        return f
    }

    // MARK: - Utilidades

    nonisolated static func estadoTermico() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "desconocido"
        }
    }

    nonisolated static func identificadorDispositivo() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
    }

    nonisolated static func guardar(_ informe: Informe) -> URL? {
        let carpeta = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let nombre = "latencia_\(informe.dispositivo)_\(informe.orden ?? "directo")_\(informe.fecha.prefix(19).replacingOccurrences(of: ":", with: "-")).json"
        let url = carpeta.appendingPathComponent(nombre)
        let codificador = JSONEncoder()
        codificador.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let datos = try? codificador.encode(informe), (try? datos.write(to: url)) != nil else { return nil }
        return url
    }
}
