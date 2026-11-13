// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Resumen de las latencias de una etapa durante una búsqueda (D12). La app no envía un dato por
// fotograma: al terminar la búsqueda envía, por etapa, cuántas medidas hubo, la media, la mediana,
// el percentil 95 y el máximo. Es lo que leen los paneles (RNF-03: percentil 95 < 200 ms).

import Foundation

public struct ResumenDeLatencias: Equatable, Sendable {
    /// Medidas que se conservan para los percentiles (a 30 fotogramas por segundo, unos 28 min de
    /// búsqueda). Más allá, la cuenta, la media y el máximo siguen siendo exactos y los percentiles
    /// se calculan con las primeras.
    public static let maximoDeMuestras = 50_000

    private var muestras: [Float] = []
    public private(set) var n = 0
    private var suma = 0.0
    public private(set) var maximo = 0.0

    public init() {}

    /// Añade una medida en milisegundos; las negativas o no finitas se ignoran.
    public mutating func anadir(_ ms: Double) {
        guard ms.isFinite, ms >= 0 else { return }
        n += 1
        suma += ms
        maximo = max(maximo, ms)
        if muestras.count < Self.maximoDeMuestras { muestras.append(Float(ms)) }
    }

    public var media: Double? { n > 0 ? suma / Double(n) : nil }

    /// Percentil por el método del rango más cercano: el menor valor que deja por debajo o igual
    /// al menos el `p` por ciento de las medidas (p en 0…100).
    public func percentil(_ p: Double) -> Double? {
        guard !muestras.isEmpty else { return nil }
        let ordenadas = muestras.sorted()
        let rango = Int((p / 100 * Double(ordenadas.count)).rounded(.up))
        return Double(ordenadas[min(max(rango, 1), ordenadas.count) - 1])
    }
}
