// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Sitios descartados por el usuario (2026-11-19). Un detector de vocabulario abierto confunde
// objetos parecidos (una funda blanca de auriculares puntuó 0,39–0,72 como «ratón») y ningún umbral
// lo evita del todo. La verificación natural de una persona ciega es el tacto: cuando dice que lo que
// tiene delante no es el objeto («no» a «¿Lo tienes?» o «no es esto»), ese punto 3D se descarta
// durante la búsqueda y las detecciones que caen cerca se ignoran. Vale para cualquier objeto, esté o
// no en el diccionario. Lógica pura con pruebas; la posición en el mundo la calcula quien tiene la
// pose de la cámara y la profundidad. Revisable en V05.

import simd

public struct SitiosDescartados: Equatable, Sendable {
    /// Distancia a un sitio descartado por debajo de la cual una detección se ignora (m). Mayor que el
    /// error de posición del ancla y menor que la separación habitual entre dos objetos de una mesa.
    public static let radio: Float = 0.15

    public private(set) var puntos: [SIMD3<Float>] = []

    public init(_ puntos: [SIMD3<Float>] = []) { self.puntos = puntos }

    public var vacio: Bool { puntos.isEmpty }

    public mutating func anadir(_ punto: SIMD3<Float>) { puntos.append(punto) }

    public mutating func vaciar() { puntos.removeAll() }

    /// El punto cae en un sitio descartado.
    public func contiene(_ punto: SIMD3<Float>) -> Bool {
        puntos.contains { simd_distance($0, punto) < Self.radio }
    }
}
