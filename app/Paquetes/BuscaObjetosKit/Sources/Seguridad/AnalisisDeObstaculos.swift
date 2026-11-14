// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Núcleo puro del monitor de obstáculos (RF-06): mapa de profundidad + pose de la cámara → estado.
// Separado de ARKit (Q01) para poder probar con mapas sintéticos las reglas de fallo seguro, que son
// las que protegen al usuario: sin medida fiable el estado es "desconocido", nunca "camino libre".

import Nucleo
import simd

/// Mapa de profundidad del LiDAR (metros) con su confianza opcional, leído píxel a píxel.
public struct MapaDeProfundidad {
    public let ancho: Int
    public let alto: Int
    /// Profundidad en metros a lo largo del eje óptico; 0 = sin medida.
    public let profundidad: (_ u: Int, _ v: Int) -> Float
    /// Confianza de ARKit (0 baja, 1 media, 2 alta); nil si el fotograma no la trae.
    public let confianza: ((_ u: Int, _ v: Int) -> UInt8)?

    public init(ancho: Int, alto: Int, profundidad: @escaping (Int, Int) -> Float,
                confianza: ((Int, Int) -> UInt8)? = nil) {
        self.ancho = ancho
        self.alto = alto
        self.profundidad = profundidad
        self.confianza = confianza
    }
}

/// Intrínsecos de la cámara ya escalados a la resolución del mapa de profundidad (píxeles).
public struct Intrinsecos: Equatable, Sendable {
    public var fx, fy, cx, cy: Float

    public init(fx: Float, fy: Float, cx: Float, cy: Float) {
        self.fx = fx; self.fy = fy; self.cx = cx; self.cy = cy
    }
}

public struct AnalisisDeObstaculos: Sendable {
    public var distanciaPrecaucion: Float = 1.0
    public var distanciaPeligro: Float = 0.5
    /// Mitad del ancho del "pasillo" que se vigila delante del usuario.
    public var semiAnchoPasillo: Float = 0.35
    /// Puntos a menos de esta altura sobre el suelo se consideran suelo.
    public var margenSuelo: Float = 0.08
    /// Puntos por encima de la cámara más este margen se ignoran (techo, lámparas).
    public var margenCabeza: Float = 0.30
    /// Mínimo de puntos para considerar que hay un obstáculo real y no ruido.
    public var minimoPuntos = 40
    /// Por debajo de esta profundidad el LiDAR no mide bien: si ocupa buena parte de la imagen,
    /// hay algo pegado a la cámara.
    public var distanciaMinimaFiable: Float = 0.15
    public var fraccionPegado: Float = 0.25
    /// Si menos de esta fracción de píxeles tiene una medida válida, no hay datos suficientes.
    public var fraccionMinimaValida: Float = 0.10
    /// Más allá de esta profundidad no se usan los puntos (el LiDAR pierde precisión).
    public var profundidadMaxima: Float = 3.0
    /// Confianza mínima aceptada (ARConfidenceLevel.medium = 1).
    public var confianzaMinima: UInt8 = 1
    /// Los puntos hasta esta distancia por detrás del más cercano forman el mismo obstáculo (m).
    public var fondoDelObstaculo: Float = 0.10

    public init(distanciaPrecaucion: Float = 1.0, distanciaPeligro: Float = 0.5) {
        self.distanciaPrecaucion = distanciaPrecaucion
        self.distanciaPeligro = distanciaPeligro
    }

    /// Altura del suelo tras ver nuevos planos horizontales. Si ARKit no clasifica el suelo, se toma
    /// el plano horizontal más bajo.
    public static func alturaSuelo(actual: Float?, planos: [(altura: Float, esSuelo: Bool)]) -> Float? {
        var resultado = actual
        for plano in planos where plano.esSuelo || resultado == nil || plano.altura < resultado! {
            resultado = min(resultado ?? plano.altura, plano.altura)
        }
        return resultado
    }

    /// - Parameters:
    ///   - camara: pose de la cámara en el mundo de ARKit (y hacia arriba; la cámara mira hacia −z local).
    ///   - alturaSuelo: altura del suelo en el mundo, si se conoce.
    ///   - clasificar: tipo del plano en el que está el obstáculo (punto, origen); solo se llama si
    ///     el obstáculo está a menos de la distancia de precaución.
    public func evaluar(_ mapa: MapaDeProfundidad, intrinsecos k: Intrinsecos, camara: simd_float4x4,
                        alturaSuelo: Float?,
                        clasificar: (_ punto: SIMD3<Float>, _ origen: SIMD3<Float>) -> String?) -> EstadoObstaculo {
        // Ejes horizontales del usuario: hacia delante y hacia la derecha, independientes de la
        // orientación del teléfono.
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
        for v in stride(from: 0, to: mapa.alto, by: 2) {
            for u in stride(from: 0, to: mapa.ancho, by: 2) {
                muestras += 1
                let d = mapa.profundidad(u, v)
                // Lo que está pegado a la cámara se cuenta aunque la confianza sea baja:
                // a esa distancia el LiDAR no da confianza alta, pero sí indica que hay algo.
                if d > 0, d < distanciaMinimaFiable {
                    pegadas += 1
                    profundidadesPegadas.append(d)
                    continue
                }
                if let confianza = mapa.confianza, confianza(u, v) < confianzaMinima { continue }
                guard d >= distanciaMinimaFiable, d < profundidadMaxima else { continue }
                validas += 1
                // Píxel -> espacio de cámara de ARKit (y hacia arriba, z hacia atrás) -> mundo.
                let local = SIMD4<Float>((Float(u) - k.cx) * d / k.fx, -(Float(v) - k.cy) * d / k.fy, -d, 1)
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
            return EstadoObstaculo(distancia: mediana, tipo: nil, nivel: .peligro, pegadoACamara: true)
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
        // Hasta dónde sube el obstáculo (RF-18): percentil 90 de las alturas del grupo más cercano,
        // para que unos pocos píxeles con ruido no lo conviertan en algo alto.
        let alturas = candidatos.prefix { $0.distancia <= distancia + fondoDelObstaculo }.map(\.punto.y).sorted()
        let cima = alturas.isEmpty ? nil : alturas[min(alturas.count - 1, alturas.count * 9 / 10)]
        return EstadoObstaculo(distancia: distancia, tipo: clasificar(representativo.punto, posicionCamara),
                               nivel: nivel, alturaCima: cima)
    }
}
