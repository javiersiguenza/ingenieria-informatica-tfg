// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Estado del monitor de obstáculos (RF-06). Migrado de la prueba de concepto.

/// Nivel de aviso de obstáculos, ordenado de menor a mayor gravedad.
public enum NivelAviso: Int, Sendable, Comparable {
    /// Sin medida fiable: nunca se presenta como "camino libre" (fallo seguro).
    case desconocido = -1
    case libre, precaucion, peligro

    public static func < (a: NivelAviso, b: NivelAviso) -> Bool { a.rawValue < b.rawValue }
}

public struct EstadoObstaculo: Equatable, Sendable {
    /// Distancia horizontal al obstáculo más cercano del pasillo, en metros.
    public var distancia: Float?
    /// Clase del plano de ARKit que atraviesa ("mesa", "pared"...), si se reconoce.
    public var tipo: String?
    public var nivel: NivelAviso
    /// Explicación hablada cuando el nivel es `desconocido`.
    public var motivo: String?
    /// Algo tapa buena parte de la cámara a menos de 15 cm de profundidad (fallo seguro). Es distinto
    /// de un obstáculo a poca distancia horizontal, como el borde de la mesa al apuntar hacia abajo.
    public var pegadoACamara: Bool
    /// Altura en el mundo (m) hasta la que llega el grupo de puntos más cercano. El modo inspección
    /// (RF-18) la compara con la del objeto: una mesa no sobresale por encima de lo que tiene encima.
    public var alturaCima: Float?

    public init(distancia: Float? = nil, tipo: String? = nil, nivel: NivelAviso = .libre, motivo: String? = nil,
                pegadoACamara: Bool = false, alturaCima: Float? = nil) {
        self.distancia = distancia
        self.tipo = tipo
        self.nivel = nivel
        self.motivo = motivo
        self.pegadoACamara = pegadoACamara
        self.alturaCima = alturaCima
    }

    public static func desconocido(_ motivo: String) -> EstadoObstaculo {
        EstadoObstaculo(nivel: .desconocido, motivo: motivo)
    }
}
