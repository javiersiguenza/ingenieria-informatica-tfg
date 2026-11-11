// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Detecta obstáculos delante del usuario con la profundidad del LiDAR (ARKit)
// y los clasifica con los planos que reconoce ARKit (mesa, asiento, pared...).

import ARKit
import Combine

enum NivelAviso: Int {
    /// Sin medida fiable: nunca se presenta como "camino libre" (fallo seguro).
    case desconocido = -1
    case libre, precaucion, peligro
}

struct EstadoObstaculo: Equatable {
    var distancia: Float?
    var tipo: String?
    var nivel: NivelAviso = .libre
    var motivo: String?

    static func desconocido(_ motivo: String) -> EstadoObstaculo {
        EstadoObstaculo(nivel: .desconocido, motivo: motivo)
    }
}

final class ObstacleMonitor: NSObject, ObservableObject, ARSessionDelegate {
    @Published private(set) var estado = EstadoObstaculo()
    @Published private(set) var msAnalisis: Double = 0
    @Published private(set) var sueloDetectado = false
    @Published private(set) var errorSoporte: String?

    let distanciaPrecaucion: Float = 1.0
    let distanciaPeligro: Float = 0.5

    /// Mitad del ancho del "pasillo" que se vigila delante del usuario.
    private let semiAnchoPasillo: Float = 0.35
    /// Puntos a menos de esta altura sobre el suelo se consideran suelo.
    private let margenSuelo: Float = 0.08
    /// Puntos por encima de la cámara más este margen se ignoran (techo, lámparas).
    private let margenCabeza: Float = 0.30
    /// Mínimo de puntos para considerar que hay un obstáculo real y no ruido.
    private let minimoPuntos = 40
    /// Por debajo de esta profundidad el LiDAR no mide bien: si ocupa buena parte de la imagen,
    /// hay algo pegado a la cámara.
    private let distanciaMinimaFiable: Float = 0.15
    private let fraccionPegado: Float = 0.25
    /// Si menos de esta fracción de píxeles tiene una medida válida, no hay datos suficientes.
    private let fraccionMinimaValida: Float = 0.10
    private let intervaloAnalisis: TimeInterval = 0.1

    private var ultimoAnalisis: TimeInterval = 0
    private var alturaSuelo: Float?
    weak var session: ARSession?
    /// Otros consumidores de fotogramas (el detector de objetos), ya que ARSession solo admite un delegado.
    var alRecibirFotograma: ((ARFrame) -> Void)?

    func configuracion() -> ARWorldTrackingConfiguration? {
        guard ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) else {
            errorSoporte = "Este dispositivo no tiene sensor LiDAR."
            return nil
        }
        let configuracion = ARWorldTrackingConfiguration()
        configuracion.frameSemantics = [.sceneDepth, .smoothedSceneDepth]
        configuracion.planeDetection = [.horizontal, .vertical]
        return configuracion
    }

    // MARK: - ARSessionDelegate

    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        actualizarSuelo(con: anchors)
    }

    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        actualizarSuelo(con: anchors)
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        alRecibirFotograma?(frame)
        guard frame.timestamp - ultimoAnalisis >= intervaloAnalisis else { return }
        ultimoAnalisis = frame.timestamp
        let inicio = CACurrentMediaTime()
        let nuevo = analizar(frame, session: session)
        msAnalisis = (CACurrentMediaTime() - inicio) * 1000
        if nuevo != estado {
            estado = nuevo
        }
    }

    // MARK: - Análisis

    private func actualizarSuelo(con anchors: [ARAnchor]) {
        for case let plano as ARPlaneAnchor in anchors where plano.alignment == .horizontal {
            let altura = plano.transform.columns.3.y
            let esSuelo: Bool
            if case .floor = plano.classification {
                esSuelo = true
            } else {
                esSuelo = false
            }
            // Si ARKit no clasifica el suelo, se toma el plano horizontal más bajo.
            if esSuelo || alturaSuelo == nil || altura < (alturaSuelo ?? .greatestFiniteMagnitude) {
                alturaSuelo = min(alturaSuelo ?? altura, altura)
                sueloDetectado = true
            }
        }
    }

    private func analizar(_ frame: ARFrame, session: ARSession) -> EstadoObstaculo {
        guard let profundidad = frame.smoothedSceneDepth ?? frame.sceneDepth else {
            return .desconocido("Sin datos de profundidad")
        }
        let mapa = profundidad.depthMap
        CVPixelBufferLockBaseAddress(mapa, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mapa, .readOnly) }
        let confianza = profundidad.confidenceMap
        if let confianza { CVPixelBufferLockBaseAddress(confianza, .readOnly) }
        defer { if let confianza { CVPixelBufferUnlockBaseAddress(confianza, .readOnly) } }

        guard let baseProfundidad = CVPixelBufferGetBaseAddress(mapa) else {
            return .desconocido("Sin datos de profundidad")
        }
        let ancho = CVPixelBufferGetWidth(mapa)
        let alto = CVPixelBufferGetHeight(mapa)
        let bytesFilaProfundidad = CVPixelBufferGetBytesPerRow(mapa)
        let baseConfianza = confianza.flatMap { CVPixelBufferGetBaseAddress($0) }
        let bytesFilaConfianza = confianza.map { CVPixelBufferGetBytesPerRow($0) } ?? 0

        // Intrínsecos de la cámara escalados a la resolución del mapa de profundidad.
        let resolucion = frame.camera.imageResolution
        let escalaX = Float(ancho) / Float(resolucion.width)
        let escalaY = Float(alto) / Float(resolucion.height)
        let k = frame.camera.intrinsics
        let fx = k[0][0] * escalaX, fy = k[1][1] * escalaY
        let cx = k[2][0] * escalaX, cy = k[2][1] * escalaY

        // Ejes horizontales del usuario: hacia delante y hacia la derecha, independientes
        // de la orientación del teléfono.
        let camara = frame.camera.transform
        let posicionCamara = SIMD3<Float>(camara.columns.3.x, camara.columns.3.y, camara.columns.3.z)
        var delante = -SIMD3<Float>(camara.columns.2.x, 0, camara.columns.2.z)
        guard simd_length(delante) > 0.2 else {
            return .desconocido("Levanta el móvil y apunta al frente")
        }
        delante = simd_normalize(delante)
        let derecha = simd_cross(delante, SIMD3<Float>(0, 1, 0))
        let alturaMinima = (alturaSuelo ?? -.greatestFiniteMagnitude) + margenSuelo
        let alturaMaxima = posicionCamara.y + margenCabeza

        var candidatos: [(distancia: Float, punto: SIMD3<Float>)] = []
        candidatos.reserveCapacity(4096)
        var muestras = 0, validas = 0, pegadas = 0
        var profundidadesPegadas: [Float] = []
        for v in stride(from: 0, to: alto, by: 2) {
            let filaProfundidad = baseProfundidad.advanced(by: v * bytesFilaProfundidad)
                .assumingMemoryBound(to: Float32.self)
            let filaConfianza = baseConfianza?.advanced(by: v * bytesFilaConfianza)
                .assumingMemoryBound(to: UInt8.self)
            for u in stride(from: 0, to: ancho, by: 2) {
                muestras += 1
                let d = filaProfundidad[u]
                // Lo que está pegado a la cámara se cuenta aunque la confianza sea baja:
                // a esa distancia el LiDAR no da confianza alta, pero sí indica que hay algo.
                if d > 0, d < distanciaMinimaFiable {
                    pegadas += 1
                    profundidadesPegadas.append(d)
                    continue
                }
                if let filaConfianza, filaConfianza[u] < UInt8(ARConfidenceLevel.medium.rawValue) { continue }
                guard d >= distanciaMinimaFiable, d < 3.0 else { continue }
                validas += 1
                // Píxel -> espacio de cámara de ARKit (y hacia arriba, z hacia atrás) -> mundo.
                let local = SIMD4<Float>((Float(u) - cx) * d / fx, -(Float(v) - cy) * d / fy, -d, 1)
                let mundo4 = camara * local
                let punto = SIMD3<Float>(mundo4.x, mundo4.y, mundo4.z)
                guard punto.y > alturaMinima, punto.y < alturaMaxima else { continue }
                let relativo = punto - posicionCamara
                let frontal = simd_dot(relativo, delante)
                guard frontal > 0.1, abs(simd_dot(relativo, derecha)) < semiAnchoPasillo else { continue }
                candidatos.append((frontal, punto))
            }
        }

        // Fallo seguro 1: algo ocupa buena parte de la imagen a menos de 15 cm.
        if Float(pegadas) / Float(max(muestras, 1)) > fraccionPegado {
            profundidadesPegadas.sort()
            let mediana = profundidadesPegadas[profundidadesPegadas.count / 2]
            return EstadoObstaculo(distancia: mediana, tipo: nil, nivel: .peligro)
        }
        // Fallo seguro 2: demasiado pocos píxeles medidos para afirmar que el camino está libre.
        guard Float(validas) / Float(max(muestras, 1)) > fraccionMinimaValida else {
            return .desconocido("No puedo medir bien, mueve el móvil despacio")
        }
        guard candidatos.count >= minimoPuntos else {
            return EstadoObstaculo(distancia: nil, tipo: nil, nivel: .libre)
        }
        candidatos.sort { $0.distancia < $1.distancia }
        // Percentil 5: robusto frente a píxeles sueltos con ruido.
        let representativo = candidatos[candidatos.count / 20]
        let distancia = representativo.distancia
        guard distancia < distanciaPrecaucion else {
            return EstadoObstaculo(distancia: distancia, tipo: nil, nivel: .libre)
        }
        let nivel: NivelAviso = distancia < distanciaPeligro ? .peligro : .precaucion
        let tipo = clasificar(representativo.punto, desde: posicionCamara, session: session)
        return EstadoObstaculo(distancia: distancia, tipo: tipo, nivel: nivel)
    }

    /// Lanza un rayo hacia el obstáculo y devuelve la clase del plano de ARKit que atraviesa, si la hay.
    private func clasificar(_ punto: SIMD3<Float>, desde origen: SIMD3<Float>, session: ARSession) -> String? {
        let direccion = simd_normalize(punto - origen)
        let consulta = ARRaycastQuery(origin: origen, direction: direccion,
                                      allowing: .existingPlaneGeometry, alignment: .any)
        guard let impacto = session.raycast(consulta).first,
              let plano = impacto.anchor as? ARPlaneAnchor else { return nil }
        let posicionImpacto = SIMD3<Float>(impacto.worldTransform.columns.3.x,
                                           impacto.worldTransform.columns.3.y,
                                           impacto.worldTransform.columns.3.z)
        guard simd_distance(posicionImpacto, punto) < 0.3 else { return nil }
        switch plano.classification {
        case .table: return "mesa"
        case .seat: return "asiento"
        case .wall: return "pared"
        case .door: return "puerta"
        case .window: return "ventana"
        default: return nil
        }
    }
}
