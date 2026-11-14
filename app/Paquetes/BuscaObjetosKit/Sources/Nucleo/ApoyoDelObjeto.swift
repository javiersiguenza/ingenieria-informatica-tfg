// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Geometría del modo inspección (RF-18, D10). Con el objeto a menos de 0,6 m, el obstáculo que ve el
// monitor suele ser la mesa donde está apoyado, y avisar de ella bloquea el guiado en el último tramo.
// Aquí se decide con la geometría si ese obstáculo puede ser el apoyo: lo es si no sobresale por
// encima del objeto. Una pared, una puerta o una persona sobresalen y siguen siendo peligro.
//
// La altura de referencia sale del plano horizontal de ARKit que hay debajo del objeto, si se conoce;
// si no, del propio punto 3D del objeto (D08). Es lógica pura: los planos los aporta
// Percepcion/PlanosHorizontales.

import simd

/// Plano horizontal que ARKit ha reconocido (mesa, encimera, asiento, suelo…): un rectángulo.
public struct PlanoHorizontal: Equatable, Sendable {
    /// Plano → mundo: origen en el centro del rectángulo, ejes x y z a lo largo de sus lados.
    public var transformacion: simd_float4x4
    /// Lados del rectángulo (m), a lo largo de x y de z.
    public var ancho, largo: Float

    public init(transformacion: simd_float4x4, ancho: Float, largo: Float) {
        self.transformacion = transformacion
        self.ancho = ancho
        self.largo = largo
    }

    /// Plano sin girar, centrado en un punto del mundo.
    public init(centro: SIMD3<Float>, ancho: Float, largo: Float) {
        var t = matrix_identity_float4x4
        t.columns.3 = SIMD4<Float>(centro, 1)
        self.init(transformacion: t, ancho: ancho, largo: largo)
    }

    /// Altura del plano en el mundo (m).
    public var altura: Float { transformacion.columns.3.y }

    /// La vertical del punto cae dentro del rectángulo, con un margen (m).
    public func cubre(_ punto: SIMD3<Float>, margen: Float) -> Bool {
        let local = transformacion.inverse * SIMD4<Float>(punto, 1)
        return abs(local.x) <= ancho / 2 + margen && abs(local.z) <= largo / 2 + margen
    }
}

/// Dónde está apoyado el objeto buscado y hasta qué altura un obstáculo cercano puede ser ese apoyo.
public struct ApoyoDelObjeto: Equatable, Sendable {
    public struct Ajustes: Equatable, Sendable {
        /// ARKit tarda en extender un plano hasta sus bordes: holgura al buscar el objeto sobre él (m).
        public var margenDelPlano: Float = 0.10
        /// El centro del objeto está como mucho a esta altura sobre su apoyo (m).
        public var alturaMaximaSobreElPlano: Float = 0.30
        /// Error admitido si el plano queda algo por encima del punto medido del objeto (m).
        public var toleranciaDelPlano: Float = 0.05
        /// Lo que puede sobresalir un obstáculo por encima del objeto sin dejar de ser su apoyo (m):
        /// cubre el error del LiDAR y otros objetos pequeños de la misma mesa.
        public var margenSobreElObjeto: Float = 0.20

        public init() {}
    }

    /// Punto 3D del objeto en el mundo (centro de su cara visible).
    public var objeto: SIMD3<Float>
    /// Altura del plano de ARKit sobre el que está; nil si ARKit no ha reconocido ninguno.
    public var alturaDelPlano: Float?
    public var ajustes: Ajustes

    public init(objeto: SIMD3<Float>, alturaDelPlano: Float? = nil, ajustes: Ajustes = Ajustes()) {
        self.objeto = objeto
        self.alturaDelPlano = alturaDelPlano
        self.ajustes = ajustes
    }

    /// Busca el plano de apoyo: el más alto de los que quedan debajo del objeto y cerca de él.
    public static func estimar(objeto: SIMD3<Float>, planos: some Sequence<PlanoHorizontal>,
                               ajustes: Ajustes = Ajustes()) -> ApoyoDelObjeto {
        let alturas = (objeto.y - ajustes.alturaMaximaSobreElPlano)...(objeto.y + ajustes.toleranciaDelPlano)
        let plano = planos
            .filter { alturas.contains($0.altura) && $0.cubre(objeto, margen: ajustes.margenDelPlano) }
            .max { $0.altura < $1.altura }
        return ApoyoDelObjeto(objeto: objeto, alturaDelPlano: plano?.altura, ajustes: ajustes)
    }

    /// Altura estimada de la parte alta del objeto: con plano, el punto medido es su centro y la otra
    /// mitad queda por encima; sin plano solo se conoce el centro.
    public var cimaDelObjeto: Float {
        guard let plano = alturaDelPlano else { return objeto.y }
        return objeto.y + max(objeto.y - plano, 0)
    }

    /// Altura máxima (mundo) que puede tener un obstáculo para ser el apoyo del objeto.
    public var tope: Float { cimaDelObjeto + ajustes.margenSobreElObjeto }

    /// Un obstáculo cuya parte alta está a esta altura puede ser la superficie donde está el objeto.
    public func explica(cimaDelObstaculo: Float) -> Bool { cimaDelObstaculo <= tope }
}
