// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Obstáculos delante del usuario con la profundidad del LiDAR (ARKit), clasificados con los planos
// que reconoce ARKit (mesa, asiento, pared...). Fallo seguro: sin medida fiable el estado es
// "desconocido", nunca "camino libre" (RF-06). Migrado de la prueba de concepto, donde se probó en el
// iPhone 14 Pro Max (2,5–11,5 ms por análisis). Esta clase solo adapta ARKit: las reglas están en
// `AnalisisDeObstaculos`, que tiene pruebas con mapas sintéticos (Q01). AD-06 prevé moverlo a un
// actor propio (D09).

import ARKit
import Nucleo
import simd

public final class MonitorDeObstaculos {
    public let analisis: AnalisisDeObstaculos
    public var distanciaPrecaucion: Float { analisis.distanciaPrecaucion }
    public var distanciaPeligro: Float { analisis.distanciaPeligro }

    private var alturaSuelo: Float?
    public var sueloDetectado: Bool { alturaSuelo != nil }

    public init(distanciaPrecaucion: Float = 1.0, distanciaPeligro: Float = 0.5) {
        analisis = AnalisisDeObstaculos(distanciaPrecaucion: distanciaPrecaucion, distanciaPeligro: distanciaPeligro)
    }

    public func actualizarSuelo(con anchors: [ARAnchor]) {
        let planos = anchors.compactMap { ancla -> (altura: Float, esSuelo: Bool)? in
            guard let plano = ancla as? ARPlaneAnchor, plano.alignment == .horizontal else { return nil }
            if case .floor = plano.classification { return (plano.transform.columns.3.y, true) }
            return (plano.transform.columns.3.y, false)
        }
        alturaSuelo = AnalisisDeObstaculos.alturaSuelo(actual: alturaSuelo, planos: planos)
    }

    /// Analiza la profundidad del fotograma y devuelve el estado de obstáculos del pasillo delantero.
    public func analizar(_ frame: ARFrame, session: ARSession) -> EstadoObstaculo {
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

        let lector = MapaDeProfundidad(
            ancho: ancho, alto: alto,
            profundidad: { u, v in
                baseProfundidad.advanced(by: v * bytesFilaProfundidad).assumingMemoryBound(to: Float32.self)[u]
            },
            confianza: baseConfianza.map { base in
                { u, v in base.advanced(by: v * bytesFilaConfianza).assumingMemoryBound(to: UInt8.self)[u] }
            })

        // Intrínsecos de la cámara escalados a la resolución del mapa de profundidad.
        let resolucion = frame.camera.imageResolution
        let escalaX = Float(ancho) / Float(resolucion.width)
        let escalaY = Float(alto) / Float(resolucion.height)
        let k = frame.camera.intrinsics
        let intrinsecos = Intrinsecos(fx: k[0][0] * escalaX, fy: k[1][1] * escalaY,
                                      cx: k[2][0] * escalaX, cy: k[2][1] * escalaY)
        return analisis.evaluar(lector, intrinsecos: intrinsecos, camara: frame.camera.transform,
                                alturaSuelo: alturaSuelo) { punto, origen in
            Self.clasificar(punto, desde: origen, session: session)
        }
    }

    /// Lanza un rayo hacia el obstáculo y devuelve la clase del plano de ARKit que atraviesa, si la hay.
    private static func clasificar(_ punto: SIMD3<Float>, desde origen: SIMD3<Float>, session: ARSession) -> String? {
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
