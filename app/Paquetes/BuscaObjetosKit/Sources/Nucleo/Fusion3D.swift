// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Fusión 3D (RF-03, AD-08): la caja del detector y la profundidad LiDAR se convierten en un punto del
// mundo de ARKit, que se sigue aunque el objeto salga de la imagen. Aquí está la parte pura (geometría
// y seguimiento del punto, con pruebas); el ARAnchor y el ARFrame los pone Percepcion/AnclaDeObjeto.
//
// Sistemas de coordenadas:
//  - Imagen en vertical normalizada (la del detector): origen arriba a la izquierda.
//  - Cámara de ARKit: x a la derecha y y hacia arriba del sensor en horizontal, z hacia quien mira.
//    Con el móvil en vertical, +y de la cámara es la derecha del usuario y −x la parte alta del móvil.
//  - Mundo de ARKit: y hacia arriba (gravedad), metros.

import Foundation
import simd

/// Lo que hace falta de la cámara de un fotograma para pasar de la imagen al mundo y al revés.
public struct PoseDeCamara: Equatable, Sendable {
    /// Cámara → mundo (`ARCamera.transform`).
    public var transformacion: simd_float4x4
    /// Intrínsecos a la resolución del sensor (`ARCamera.intrinsics`).
    public var intrinsecos: simd_float3x3
    /// Resolución del sensor en horizontal, en píxeles.
    public var ancho, alto: Float

    public init(transformacion: simd_float4x4, intrinsecos: simd_float3x3, ancho: Float, alto: Float) {
        self.transformacion = transformacion
        self.intrinsecos = intrinsecos
        self.ancho = ancho
        self.alto = alto
    }

    public var posicion: SIMD3<Float> { transformacion.columns.3.xyz }
}

/// Dónde está el punto seguido respecto al móvil en este instante.
public struct PosicionRelativa: Equatable, Sendable {
    /// Distancia en línea recta de la cámara al objeto (m).
    public var distancia: Float
    /// Ángulo horizontal respecto a donde apunta el móvil (rad; positivo = a la derecha).
    public var azimut: Float
    /// Ángulo sobre la horizontal (rad; positivo = por encima de la cámara).
    public var elevacion: Float
    /// Punto en la imagen vertical normalizada; nil si queda detrás de la cámara.
    public var proyeccion: SIMD2<Double>?
    /// El punto cae dentro de la imagen (con margen): el detector debería poder verlo.
    public var enEncuadre: Bool

    public init(distancia: Float, azimut: Float, elevacion: Float, proyeccion: SIMD2<Double>?, enEncuadre: Bool) {
        self.distancia = distancia
        self.azimut = azimut
        self.elevacion = elevacion
        self.proyeccion = proyeccion
        self.enEncuadre = enEncuadre
    }

    public var direccion: Direccion { Direccion(azimut: azimut) }
}

public enum Fusion3D {
    /// Margen de la imagen (fracción) dentro del cual un punto se considera «en encuadre».
    public static let margenEncuadre = 0.05

    /// Punto de la imagen vertical (normalizado) con su profundidad LiDAR (m, a lo largo del eje de la
    /// cámara) → punto en el mundo.
    public static func puntoEnMundo(x: Double, y: Double, profundidad: Float, camara: PoseDeCamara) -> SIMD3<Float> {
        let sensor = Orientacion.retratoASensor(x: x, y: y)
        let px = Float(sensor.x) * camara.ancho, py = Float(sensor.y) * camara.alto
        let k = camara.intrinsecos
        // La imagen tiene la y hacia abajo y la cámara de ARKit hacia arriba; mira hacia −z.
        let local = SIMD4<Float>((px - k[2][0]) / k[0][0] * profundidad,
                                 -(py - k[2][1]) / k[1][1] * profundidad,
                                 -profundidad, 1)
        return (camara.transformacion * local).xyz
    }

    /// Punto del mundo → imagen vertical normalizada (puede salirse de 0…1) y profundidad; nil si
    /// está detrás de la cámara.
    public static func proyectar(_ punto: SIMD3<Float>, camara: PoseDeCamara) -> (x: Double, y: Double, profundidad: Float)? {
        let local = camara.transformacion.inverse * SIMD4<Float>(punto, 1)
        let profundidad = -local.z
        guard profundidad > 0.01 else { return nil }
        let k = camara.intrinsecos
        let u = Double((k[0][0] * local.x / profundidad + k[2][0]) / camara.ancho)
        let v = Double((-k[1][1] * local.y / profundidad + k[2][1]) / camara.alto)
        // Inversa de Orientacion.retratoASensor: sensor (u, v) = (y, 1 − x).
        return (1 - v, u, profundidad)
    }

    /// Distancia y ángulos del punto respecto al móvil.
    public static func posicionRelativa(de punto: SIMD3<Float>, camara: PoseDeCamara) -> PosicionRelativa {
        let v = punto - camara.posicion
        let distancia = simd_length(v)
        let rumbo = rumboHorizontal(camara)
        let derecha = simd_cross(rumbo, SIMD3<Float>(0, 1, 0))
        let azimut = atan2(simd_dot(v, derecha), simd_dot(v, rumbo))
        let elevacion = distancia > 0 ? asin(max(-1, min(1, v.y / distancia))) : 0
        let p = proyectar(punto, camara: camara)
        let rango = margenEncuadre...(1 - margenEncuadre)
        return PosicionRelativa(distancia: distancia, azimut: azimut, elevacion: elevacion,
                                proyeccion: p.map { SIMD2($0.x, $0.y) },
                                enEncuadre: p.map { rango.contains($0.x) && rango.contains($0.y) } ?? false)
    }

    /// Hacia dónde «mira» el usuario en el plano horizontal. Normalmente es el eje de la cámara; si el
    /// móvil apunta casi en vertical (al suelo o al techo), ese eje no tiene componente horizontal
    /// fiable y se usa la parte alta del móvil, que entonces señala hacia delante.
    static func rumboHorizontal(_ camara: PoseDeCamara) -> SIMD3<Float> {
        let frente = -camara.transformacion.columns.2.xyz
        let horizontal = SIMD3<Float>(frente.x, 0, frente.z)
        if simd_length(horizontal) >= 0.5 { return simd_normalize(horizontal) }  // inclinación ≤ 60°
        let arribaDelMovil = -camara.transformacion.columns.0.xyz
        let alternativo = frente.y < 0 ? arribaDelMovil : -arribaDelMovil
        let h = SIMD3<Float>(alternativo.x, 0, alternativo.z)
        return simd_length(h) > 1e-4 ? simd_normalize(h) : SIMD3<Float>(0, 0, -1)
    }
}

/// Seguimiento del punto 3D del objeto buscado: suaviza las medidas, resiste una medida suelta en otro
/// sitio (falso positivo), se muda si el objeto aparece de forma repetida en otro lugar y caduca si
/// pasa demasiado tiempo sin verlo.
public struct PistaDeObjeto: Sendable {
    public struct Ajustes: Sendable {
        /// Peso de cada medida nueva en la media móvil exponencial.
        public var suavizado: Float = 0.3
        /// Una medida a más de max(saltoMinimo, saltoRelativo × distancia) del punto no lo mueve (m).
        public var saltoMinimo: Float = 0.25
        public var saltoRelativo: Float = 0.15
        /// Medidas seguidas en el sitio nuevo para mudar el punto.
        public var confirmacionesParaReubicar = 3
        /// Tiempo máximo sin verlo con el punto fuera de la imagen (s). RF-03 pide ≥ 10 s.
        public var caducidadFueraDeEncuadre: TimeInterval = 15
        /// Tiempo máximo sin verlo con el punto dentro de la imagen: si debería verse y no se ve, el
        /// objeto ya no está ahí o nunca estuvo (s).
        public var caducidadEnEncuadre: TimeInterval = 4
        /// Memoria según la confianza (2026-11-19): con menos de `observacionesFiables` medidas el
        /// objeto solo se vio un instante y su punto se olvida a los `caducidadDestello` s, dentro o
        /// fuera de la imagen. Un destello (o un falso positivo) no se recuerda 15 s.
        public var observacionesFiables = 10
        public var caducidadDestello: TimeInterval = 3

        public init() {}
    }

    public enum Cambio: Equatable, Sendable {
        /// Primera medida: nace el punto.
        case creada
        /// Medida coherente: el punto se ajusta.
        case actualizada
        /// Medida lejos del punto, todavía sin confirmar: no cambia nada.
        case enDuda
        /// El objeto se ha visto varias veces seguidas en otro sitio: el punto se muda.
        case reubicada
    }

    public var ajustes: Ajustes
    public private(set) var posicion: SIMD3<Float>?
    public private(set) var observaciones = 0
    private var alternativa: SIMD3<Float>?
    private var vecesAlternativa = 0
    private var ultimoPaso: TimeInterval?
    private var sinVerEnEncuadre: TimeInterval = 0
    private var sinVerFuera: TimeInterval = 0

    public init(ajustes: Ajustes = Ajustes()) { self.ajustes = ajustes }

    /// Nueva medida del objeto (detección confirmada con profundidad).
    /// - Parameter distanciaCamara: distancia a la que se midió; el LiDAR pierde precisión con ella.
    @discardableResult
    public mutating func observar(_ punto: SIMD3<Float>, distanciaCamara: Float, ahora: TimeInterval) -> Cambio {
        guard let actual = posicion else {
            posicion = punto
            observaciones = 1
            visto(ahora)
            return .creada
        }
        let salto = max(ajustes.saltoMinimo, ajustes.saltoRelativo * distanciaCamara)
        if simd_distance(punto, actual) <= salto {
            posicion = simd_mix(actual, punto, SIMD3<Float>(repeating: ajustes.suavizado))
            observaciones += 1
            alternativa = nil
            vecesAlternativa = 0
            visto(ahora)
            return .actualizada
        }
        if let a = alternativa, simd_distance(punto, a) <= salto {
            alternativa = simd_mix(a, punto, SIMD3<Float>(repeating: 0.5))
            vecesAlternativa += 1
        } else {
            alternativa = punto
            vecesAlternativa = 1
        }
        guard vecesAlternativa >= ajustes.confirmacionesParaReubicar else { return .enDuda }
        posicion = alternativa
        observaciones = vecesAlternativa
        alternativa = nil
        vecesAlternativa = 0
        visto(ahora)
        return .reubicada
    }

    /// Fotograma sin medida válida del objeto. Devuelve false si el punto ha caducado (y lo olvida).
    @discardableResult
    public mutating func avanzarSinVer(enEncuadre: Bool, ahora: TimeInterval) -> Bool {
        guard posicion != nil else { return false }
        // Un hueco largo entre fotogramas (app en segundo plano) no cuenta entero.
        let dt = min(0.5, max(0, ahora - (ultimoPaso ?? ahora)))
        ultimoPaso = ahora
        if enEncuadre { sinVerEnEncuadre += dt } else { sinVerFuera += dt }
        let destello = observaciones < ajustes.observacionesFiables
        let limiteEn = destello ? min(ajustes.caducidadEnEncuadre, ajustes.caducidadDestello) : ajustes.caducidadEnEncuadre
        let limiteFuera = destello ? min(ajustes.caducidadFueraDeEncuadre, ajustes.caducidadDestello)
                                   : ajustes.caducidadFueraDeEncuadre
        if sinVerEnEncuadre > limiteEn || sinVerFuera > limiteFuera {
            reiniciar()
            return false
        }
        return true
    }

    /// ARKit ha corregido su mapa y ha movido el ancla: el punto se mueve con ella.
    public mutating func corregir(_ delta: simd_float4x4) {
        if let p = posicion { posicion = (delta * SIMD4<Float>(p, 1)).xyz }
        if let a = alternativa { alternativa = (delta * SIMD4<Float>(a, 1)).xyz }
    }

    public mutating func reiniciar() {
        posicion = nil
        observaciones = 0
        alternativa = nil
        vecesAlternativa = 0
        ultimoPaso = nil
        sinVerEnEncuadre = 0
        sinVerFuera = 0
    }

    private mutating func visto(_ ahora: TimeInterval) {
        ultimoPaso = ahora
        sinVerEnEncuadre = 0
        sinVerFuera = 0
    }
}

extension SIMD4 where Scalar == Float {
    var xyz: SIMD3<Float> { SIMD3(x, y, z) }
}
