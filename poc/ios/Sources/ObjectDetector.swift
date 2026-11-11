// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Detector de vocabulario abierto (YOLO-World v2 S en Core ML) con el vector de la consulta como
// entrada. Busca un único objeto por fotograma y calcula su dirección y su distancia con el LiDAR.

import ARKit
import CoreML
import Vision

struct Consulta: Decodable, Hashable {
    let es: String
    let en: String
    /// Rango plausible del lado mayor del objeto, en metros.
    let tamano: [Float]?
    let vector: [Float]

    static func == (a: Consulta, b: Consulta) -> Bool { a.en == b.en }
    func hash(into hasher: inout Hasher) { hasher.combine(en) }
}

struct Deteccion: Equatable {
    /// Rectángulo en coordenadas de la vista (puntos).
    var rectVista: CGRect
    var puntuacion: Float
    var distancia: Float?
    var direccion: String
}

final class ObjectDetector: ObservableObject {
    @Published private(set) var deteccion: Deteccion?
    @Published private(set) var msDetector: Double = 0
    @Published private(set) var hzDetector: Double = 0
    /// Mejor puntuación del último fotograma, aunque no supere el umbral (para calibrar).
    @Published private(set) var mejorPuntuacion: Float = 0
    /// Candidatos del último fotograma descartados por tener un tamaño físico imposible para el objeto.
    @Published private(set) var descartadosPorTamano = 0
    @Published var consulta: Consulta {
        didSet {
            historial.removeAll()
            cola.async { [weak self] in self?.cargarVector() }
        }
    }
    let consultas: [Consulta]

    /// Tamaño de la vista de cámara, para pasar de coordenadas de imagen a pantalla.
    var tamanoVista: CGSize = .zero
    /// Calibrado con la prueba 6: sin el objeto la puntuación máxima queda en 0,001–0,022.
    let umbral: Float = 0.10
    /// El objeto debe superar el umbral en `minimoConfirmaciones` de los últimos `ventana` fotogramas.
    private let ventana = 5
    private let minimoConfirmaciones = 3
    private var historial: [Bool] = []

    private let modelo: VNCoreMLModel
    private let cola = DispatchQueue(label: "detector", qos: .userInitiated)
    private var ocupado = false
    private var ultimasMarcas: [CFTimeInterval] = []

    init?() {
        guard let urlModelo = Bundle.main.url(forResource: "yolov8s-worldv2-texto", withExtension: "mlmodelc"),
              let urlConsultas = Bundle.main.url(forResource: "consultas", withExtension: "json"),
              let datos = try? Data(contentsOf: urlConsultas),
              let consultas = try? JSONDecoder().decode([Consulta].self, from: datos),
              let primera = consultas.first else { return nil }
        let configuracion = MLModelConfiguration()
        configuracion.computeUnits = .all
        guard let ml = try? MLModel(contentsOf: urlModelo, configuration: configuracion),
              let vision = try? VNCoreMLModel(for: ml) else { return nil }
        vision.inputImageFeatureName = "imagen"
        modelo = vision
        self.consultas = consultas
        consulta = primera
        cola.sync { cargarVector() }
    }

    /// Fija el vector de la consulta como segunda entrada del modelo (además de la imagen).
    private func cargarVector() {
        guard let vector = try? MLMultiArray(shape: [1, 1, 512], dataType: .float16) else { return }
        let puntero = vector.dataPointer.bindMemory(to: Float16.self, capacity: 512)
        for (i, valor) in consulta.vector.enumerated() { puntero[i] = Float16(valor) }
        modelo.featureProvider = try? MLDictionaryFeatureProvider(
            dictionary: ["texto": MLFeatureValue(multiArray: vector)])
    }

    /// Procesa un fotograma si el detector está libre (descarta fotogramas en lugar de encolarlos).
    func procesar(_ frame: ARFrame) {
        guard !ocupado, tamanoVista != .zero else { return }
        ocupado = true
        let tamano = tamanoVista
        let rango = consulta.tamano
        cola.async { [weak self] in
            guard let self else { return }
            let inicio = CACurrentMediaTime()
            let resultado = self.detectar(en: frame, tamanoVista: tamano, rangoTamano: rango)
            let ms = (CACurrentMediaTime() - inicio) * 1000
            DispatchQueue.main.async {
                self.mejorPuntuacion = resultado?.puntuacion ?? 0
                let supera = (resultado?.puntuacion ?? 0) >= self.umbral
                self.historial.append(supera)
                if self.historial.count > self.ventana { self.historial.removeFirst() }
                let confirmado = self.historial.filter { $0 }.count >= self.minimoConfirmaciones
                self.deteccion = (supera && confirmado) ? resultado : nil
                self.msDetector = ms
                self.registrarMarca()
                self.ocupado = false
            }
        }
    }

    private func registrarMarca() {
        let ahora = CACurrentMediaTime()
        ultimasMarcas.append(ahora)
        ultimasMarcas.removeAll { ahora - $0 > 1 }
        hzDetector = Double(ultimasMarcas.count)
    }

    private func detectar(en frame: ARFrame, tamanoVista: CGSize, rangoTamano: [Float]?) -> Deteccion? {
        let peticion = VNCoreMLRequest(model: modelo)
        peticion.imageCropAndScaleOption = .scaleFit  // mantiene proporción y rellena (letterbox)
        // El sensor está en horizontal; .right lo pone de pie para el móvil en vertical.
        let manejador = VNImageRequestHandler(cvPixelBuffer: frame.capturedImage, orientation: .right)
        guard (try? manejador.perform([peticion])) != nil,
              let observacion = peticion.results?.first as? VNCoreMLFeatureValueObservation,
              let salida = observacion.featureValue.multiArrayValue else { return nil }

        // salida: [1, 5, 8400] -> (cx, cy, w, h, puntuación) por ancla, en píxeles de la entrada 640x640.
        let anclas = salida.shape[2].intValue
        let paso = salida.strides[1].intValue
        var leer: (Int, Int) -> Float
        if salida.dataType == .float16 {
            let p = salida.dataPointer.bindMemory(to: Float16.self, capacity: salida.count)
            leer = { c, i in Float(p[c * paso + i]) }
        } else {
            let p = salida.dataPointer.bindMemory(to: Float32.self, capacity: salida.count)
            leer = { c, i in p[c * paso + i] }
        }
        // Candidatos ordenados por puntuación; se revisan los mejores hasta encontrar uno de tamaño plausible.
        var candidatos: [(indice: Int, puntuacion: Float)] = []
        for i in 0..<anclas {
            let s = leer(4, i)
            if s > 0.01 { candidatos.append((i, s)) }
        }
        candidatos.sort { $0.puntuacion > $1.puntuacion }

        // Deshacer el letterbox: imagen vertical (alto = ancho del sensor) encajada en 640x640.
        let anchoSensor = CGFloat(CVPixelBufferGetWidth(frame.capturedImage))
        let altoSensor = CGFloat(CVPixelBufferGetHeight(frame.capturedImage))
        let anchoVertical = altoSensor, altoVertical = anchoSensor
        let escala = 640 / max(anchoVertical, altoVertical)
        let margenX = (640 - anchoVertical * escala) / 2
        let margenY = (640 - altoVertical * escala) / 2
        func normalizado(_ x: Float, _ y: Float) -> CGPoint {
            CGPoint(x: (CGFloat(x) - margenX) / (anchoVertical * escala),
                    y: (CGFloat(y) - margenY) / (altoVertical * escala))
        }
        // Vertical normalizado -> sensor normalizado (inverso de la orientación .right).
        func aSensor(_ p: CGPoint) -> CGPoint { CGPoint(x: p.y, y: 1 - p.x) }
        let k = frame.camera.intrinsics
        let fx = CGFloat(k[0][0]), fy = CGFloat(k[1][1])

        var descartados = 0
        var elegido: (indice: Int, puntuacion: Float, distancia: Float?)?
        for candidato in candidatos.prefix(30) {
            let i = candidato.indice
            let centro = normalizado(leer(0, i), leer(1, i))
            let distancia = profundidad(en: aSensor(centro), frame: frame)
            // Tamaño físico = tamaño en píxeles del sensor × distancia / focal. El eje horizontal de la
            // imagen vertical es el eje y del sensor (focal fy) y el vertical, el eje x (focal fx).
            if let distancia, let rango = rangoTamano, rango.count == 2 {
                let anchoM = CGFloat(leer(2, i)) / (anchoVertical * escala) * altoSensor * CGFloat(distancia) / fy
                let altoM = CGFloat(leer(3, i)) / (altoVertical * escala) * anchoSensor * CGFloat(distancia) / fx
                let tamano = Float(max(anchoM, altoM))
                if tamano < rango[0] || tamano > rango[1] {
                    descartados += 1
                    continue
                }
            }
            elegido = (i, candidato.puntuacion, distancia)
            break
        }
        let totalDescartados = descartados
        DispatchQueue.main.async { self.descartadosPorTamano = totalDescartados }
        guard let elegido else { return nil }
        let mejorPuntuacion = elegido.puntuacion

        let cx = leer(0, elegido.indice), cy = leer(1, elegido.indice)
        let w = leer(2, elegido.indice), h = leer(3, elegido.indice)
        let esquinas = [normalizado(cx - w / 2, cy - h / 2), normalizado(cx + w / 2, cy + h / 2)]
        let centro = normalizado(cx, cy)
        let transformacion = frame.displayTransform(for: .portrait, viewportSize: tamanoVista)
        let puntosVista = esquinas.map { esquina -> CGPoint in
            let v = aSensor(esquina).applying(transformacion)
            return CGPoint(x: v.x * tamanoVista.width, y: v.y * tamanoVista.height)
        }
        let rect = CGRect(x: min(puntosVista[0].x, puntosVista[1].x), y: min(puntosVista[0].y, puntosVista[1].y),
                          width: abs(puntosVista[1].x - puntosVista[0].x), height: abs(puntosVista[1].y - puntosVista[0].y))

        let direccion: String
        switch centro.x {
        case ..<0.33: direccion = "a tu izquierda"
        case 0.66...: direccion = "a tu derecha"
        default: direccion = "delante de ti"
        }
        return Deteccion(rectVista: rect, puntuacion: mejorPuntuacion, distancia: elegido.distancia,
                         direccion: direccion)
    }

    /// Mediana de la profundidad LiDAR en una ventana 5x5 alrededor del punto (coordenadas del sensor).
    private func profundidad(en punto: CGPoint, frame: ARFrame) -> Float? {
        guard let mapa = (frame.smoothedSceneDepth ?? frame.sceneDepth)?.depthMap else { return nil }
        CVPixelBufferLockBaseAddress(mapa, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mapa, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mapa) else { return nil }
        let ancho = CVPixelBufferGetWidth(mapa), alto = CVPixelBufferGetHeight(mapa)
        let fila = CVPixelBufferGetBytesPerRow(mapa)
        let u = Int(punto.x * CGFloat(ancho)), v = Int(punto.y * CGFloat(alto))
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
