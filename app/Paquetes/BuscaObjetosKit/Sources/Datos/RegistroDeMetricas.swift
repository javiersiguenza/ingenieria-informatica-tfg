// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Contrato del registro de métricas por sesión de búsqueda (RF-10). Nunca guarda imágenes ni texto
// libre del entorno (RNF-10). La implementación con SwiftData (AD-12) y el envío opcional y
// seudónimo a la plataforma (AD-16) llegan con D12; el cliente de la API y el Llavero, con D13.

import Foundation
import Nucleo

public enum ResultadoBusqueda: String, Codable, Sendable {
    case encontrado, cancelado, tiempoAgotado, noEntendido
}

public protocol RegistroDeMetricas: AnyObject {
    func iniciarSesion(objeto: String, ahora: Date)
    /// Latencia de una etapa del bucle (p. ej. "detector", "obstaculos"), en milisegundos.
    func registrarLatencia(etapa: String, milisegundos: Double)
    func registrarAviso(nivel: NivelAviso)
    func finalizarSesion(resultado: ResultadoBusqueda, ahora: Date)
}

/// Implementación vacía hasta D12.
public final class RegistroDeMetricasNulo: RegistroDeMetricas {
    public init() {}
    public func iniciarSesion(objeto: String, ahora: Date) {}
    public func registrarLatencia(etapa: String, milisegundos: Double) {}
    public func registrarAviso(nivel: NivelAviso) {}
    public func finalizarSesion(resultado: ResultadoBusqueda, ahora: Date) {}
}
