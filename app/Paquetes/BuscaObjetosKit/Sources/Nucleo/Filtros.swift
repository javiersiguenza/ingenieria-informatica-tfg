// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Piezas puras del filtro de detecciones (RF-16, AD-07): tamaño físico con LiDAR y confirmación
// k de n fotogramas. Migradas de la prueba de concepto; el umbral por objeto llega con D04.

public enum TamanoFisico {
    /// Tamaño real de un lado (m) = tamaño en píxeles del sensor × distancia / focal en píxeles.
    public static func lado(pixeles: Float, distancia: Float, focal: Float) -> Float {
        guard focal > 0 else { return .infinity }
        return pixeles * distancia / focal
    }

    /// Indica si el lado mayor de la caja cae dentro del rango plausible del objeto.
    /// Sin rango definido no se descarta nada.
    public static func esPlausible(ladoMayor: Float, rango: ClosedRange<Float>?) -> Bool {
        guard let rango else { return true }
        return rango.contains(ladoMayor)
    }
}

/// El objeto debe superar el umbral en `minimo` de los últimos `ventana` fotogramas.
public struct ConfirmacionKdeN: Sendable {
    public let ventana: Int
    public let minimo: Int
    private var historial: [Bool] = []

    public init(minimo: Int = 3, ventana: Int = 5) {
        precondition(minimo >= 1 && minimo <= ventana, "Se necesita 1 ≤ k ≤ n")
        self.minimo = minimo
        self.ventana = ventana
    }

    /// Registra si el fotograma actual supera el umbral y devuelve si la detección queda confirmada.
    @discardableResult
    public mutating func registrar(_ supera: Bool) -> Bool {
        historial.append(supera)
        if historial.count > ventana { historial.removeFirst(historial.count - ventana) }
        return supera && historial.filter { $0 }.count >= minimo
    }

    public mutating func reiniciar() { historial.removeAll() }

    /// Algún fotograma de la ventana superó el umbral.
    public var algunAcierto: Bool { historial.contains(true) }
}
