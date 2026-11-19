// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Detector de la app: YOLOE-26 L en Core ML (AD-02) con el vector de la consulta como segunda entrada
// (AD-03). Entrada «imagen» 640 × 640 y «texto» [1, 1, 512] FP16; salida «salida» [1, 5, 8400] =
// cx, cy, w, h y puntuación por ancla, en píxeles del cuadrado, sin NMS (solo interesa el mejor
// candidato de tamaño plausible). Trabaja en una cola propia; el coordinador solo le pasa un
// fotograma cuando está libre (AD-06).

import ARKit
import CoreML
import Nucleo
import QuartzCore

public final class DetectorYOLOE: DetectorDeObjetos {
    private let modelo: MLModel
    private let preparador: PreparadorDeImagen
    private let cola = DispatchQueue(label: "detector.yoloe", qos: .userInitiated)
    // Estado de la consulta: solo se toca desde `cola`.
    private var texto: MLMultiArray?
    private var consulta: ConsultaDeObjeto?
    private var filtro = FiltroDeDetecciones()
    private var sitios = SitiosDescartados()
    /// Puntuación mínima para considerar un ancla (por debajo es fondo; acelera la decodificación).
    private let puntuacionMinima: Float = 0.01

    /// - Parameter url: modelo compilado (.mlmodelc) dentro del paquete de la app.
    public init(url: URL, unidades: MLComputeUnits = .all) throws {
        let configuracion = MLModelConfiguration()
        configuracion.computeUnits = unidades
        modelo = try MLModel(contentsOf: url, configuration: configuracion)
        preparador = try PreparadorDeImagen()
    }

    public func fijar(_ consulta: ConsultaDeObjeto) {
        cola.async { [self] in
            let dimension = consulta.vector.count
            guard let vector = try? MLMultiArray(shape: [1, 1, NSNumber(value: dimension)], dataType: .float16)
            else { return }
            let puntero = vector.dataPointer.bindMemory(to: Float16.self, capacity: dimension)
            for (i, valor) in consulta.vector.enumerated() { puntero[i] = Float16(valor) }
            texto = vector
            self.consulta = consulta
            filtro.reiniciar()
        }
    }

    public func descartar(_ sitios: SitiosDescartados) {
        cola.async { [self] in
            self.sitios = sitios
            filtro.reiniciar()
        }
    }

    public func detectar(en frame: ARFrame) async -> ResultadoDeteccion {
        // Se copia solo lo necesario para no retener el ARFrame entero (bloquearía el pool de ARKit).
        // La pose solo vale con seguimiento fiable; sin ella no se puede comprobar si un candidato
        // cae en un sitio descartado.
        var camara: PoseDeCamara?
        if case .normal = frame.camera.trackingState { camara = PoseDeCamara(frame) }
        return await detectar(imagen: frame.capturedImage,
                              profundidad: (frame.smoothedSceneDepth ?? frame.sceneDepth)?.depthMap,
                              intrinsecos: frame.camera.intrinsics, camara: camara)
    }

    /// Lo mismo sin ARFrame: imagen 420f del sensor (horizontal), mapa de profundidad opcional e
    /// intrínsecos a la resolución de la imagen. Permite las pruebas de integración con fotos (Q01).
    public func detectar(imagen: CVPixelBuffer, profundidad: CVPixelBuffer?,
                         intrinsecos: simd_float3x3, camara: PoseDeCamara? = nil) async -> ResultadoDeteccion {
        let datos = DatosFotograma(imagen: imagen, profundidad: profundidad, intrinsecos: intrinsecos, camara: camara)
        return await withCheckedContinuation { continuacion in
            cola.async { [self] in continuacion.resume(returning: procesar(datos)) }
        }
    }

    // MARK: - En la cola del detector

    private struct DatosFotograma: @unchecked Sendable {
        let imagen: CVPixelBuffer
        let profundidad: CVPixelBuffer?
        let intrinsecos: simd_float3x3
        let camara: PoseDeCamara?
    }

    private func procesar(_ datos: DatosFotograma) -> ResultadoDeteccion {
        let vacio = ResultadoFiltro(deteccion: nil, mejorPuntuacion: 0, descartadosPorTamano: 0)
        guard let texto, let consulta else { return ResultadoDeteccion(filtro: vacio) }
        let t0 = CACurrentMediaTime()
        guard let entrada = try? preparador.preparar(datos.imagen), let letterbox = preparador.letterbox
        else { return ResultadoDeteccion(filtro: vacio) }
        let t1 = CACurrentMediaTime()
        guard let proveedor = try? MLDictionaryFeatureProvider(dictionary: [
                  "imagen": MLFeatureValue(pixelBuffer: entrada), "texto": MLFeatureValue(multiArray: texto)]),
              let prediccion = try? modelo.prediction(from: proveedor),
              let salida = prediccion.featureValue(for: "salida")?.multiArrayValue
        else { return ResultadoDeteccion(filtro: vacio) }
        let t2 = CACurrentMediaTime()

        let candidatos = Self.decodificar(salida, letterbox: letterbox, puntuacionMinima: puntuacionMinima)
        let anchoSensor = Float(CVPixelBufferGetWidth(datos.imagen))
        let altoSensor = Float(CVPixelBufferGetHeight(datos.imagen))
        let fx = datos.intrinsecos[0][0], fy = datos.intrinsecos[1][1]
        let resultado = filtro.filtrar(candidatos, umbral: consulta.umbral, rangoTamano: consulta.rangoTamano) { c in
            let centro = Orientacion.retratoASensor(x: c.x + c.ancho / 2, y: c.y + c.alto / 2)
            guard let profundidad = datos.profundidad,
                  let distancia = Profundidad.mediana(en: centro, mapa: profundidad) else { return (nil, nil) }
            // El eje horizontal de la imagen vertical es el eje y del sensor (focal fy) y el vertical, el x (fx).
            let ancho = TamanoFisico.lado(pixeles: Float(c.ancho) * altoSensor, distancia: distancia, focal: fy)
            let alto = TamanoFisico.lado(pixeles: Float(c.alto) * anchoSensor, distancia: distancia, focal: fx)
            return (distancia, max(ancho, alto))
        } descartado: { [sitios] c, distancia in
            guard !sitios.vacio, let distancia, let camara = datos.camara else { return false }
            let punto = Fusion3D.puntoEnMundo(x: c.x + c.ancho / 2, y: c.y + c.alto / 2, profundidad: distancia, camara: camara)
            return sitios.contiene(punto)
        }
        let t3 = CACurrentMediaTime()
        return ResultadoDeteccion(filtro: resultado, msPreparacion: (t1 - t0) * 1000,
                                  msModelo: (t2 - t1) * 1000, msTotal: (t3 - t0) * 1000)
    }

    /// Salida [1, 5, anclas] (cx, cy, w, h, puntuación en píxeles del cuadrado, FP16 o FP32 y con
    /// cualquier stride) → candidatos con caja normalizada en la imagen vertical.
    static func decodificar(_ salida: MLMultiArray, letterbox: Letterbox, puntuacionMinima: Float) -> [Candidato] {
        let anclas = salida.shape[2].intValue
        let paso = salida.strides[1].intValue
        let pasoAncla = salida.strides[2].intValue
        var candidatos: [Candidato] = []
        func recorrer<T: BinaryFloatingPoint>(_ tipo: T.Type) {
            let p = salida.dataPointer.bindMemory(to: T.self, capacity: salida.count)
            for i in 0..<anclas {
                let s = Float(p[4 * paso + i * pasoAncla])
                guard s > puntuacionMinima else { continue }
                let caja = letterbox.cajaNormalizada(cx: Float(p[i * pasoAncla]), cy: Float(p[paso + i * pasoAncla]),
                                                     ancho: Float(p[2 * paso + i * pasoAncla]),
                                                     alto: Float(p[3 * paso + i * pasoAncla]))
                candidatos.append(Candidato(x: caja.x, y: caja.y, ancho: caja.ancho, alto: caja.alto, puntuacion: s))
            }
        }
        if salida.dataType == .float16 { recorrer(Float16.self) } else { recorrer(Float32.self) }
        return candidatos
    }
}

public enum Profundidad {
    /// Mediana de la profundidad LiDAR (m) en una ventana 5 × 5 alrededor del punto (sensor normalizado).
    public static func mediana(en punto: (x: Double, y: Double), mapa: CVPixelBuffer) -> Float? {
        CVPixelBufferLockBaseAddress(mapa, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mapa, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mapa) else { return nil }
        let ancho = CVPixelBufferGetWidth(mapa), alto = CVPixelBufferGetHeight(mapa)
        let fila = CVPixelBufferGetBytesPerRow(mapa)
        let u = Int(punto.x * Double(ancho)), v = Int(punto.y * Double(alto))
        var valores: [Float] = []
        for dv in -2...2 {
            for du in -2...2 {
                let x = u + du, y = v + dv
                guard x >= 0, x < ancho, y >= 0, y < alto else { continue }
                let d = base.advanced(by: y * fila).assumingMemoryBound(to: Float32.self)[x]
                if d > 0 { valores.append(d) }
            }
        }
        guard !valores.isEmpty else { return nil }
        valores.sort()
        return valores[valores.count / 2]
    }
}
