// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Función distancia → ritmo de vibración, tipo "sensor de aparcamiento". Es pura y tiene pruebas
// unitarias (criterio de aceptación de RF-04).

import Foundation

public enum PatronHaptico {
    /// Intervalo entre pulsos en el punto más cercano y a la distancia máxima, en segundos.
    public static let intervaloMinimo: TimeInterval = 0.08
    public static let intervaloMaximo: TimeInterval = 0.5
    /// Por debajo de esta distancia el ritmo ya es el máximo.
    public static let distanciaSaturacion: Float = 0.3

    /// Distancia en metros → segundos entre pulsos; nil si está más lejos que `maxima` (sin vibración).
    public static func intervalo(paraDistancia distancia: Float, maxima: Float) -> TimeInterval? {
        guard distancia < maxima else { return nil }
        let tramo = max(maxima - distanciaSaturacion, .ulpOfOne)
        let t = max(0, min(1, (distancia - distanciaSaturacion) / tramo))
        return intervaloMinimo + TimeInterval(t) * (intervaloMaximo - intervaloMinimo)
    }
}
