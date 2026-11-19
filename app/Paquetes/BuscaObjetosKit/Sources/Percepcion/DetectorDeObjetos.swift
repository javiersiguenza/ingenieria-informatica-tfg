// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Contrato del detector de vocabulario abierto (RF-02) y su resultado por fotograma.

import ARKit
import Nucleo

public struct ResultadoDeteccion: Sendable {
    public var filtro: ResultadoFiltro
    /// Milisegundos de cada etapa: preparación de imagen, modelo y total (incluye decodificar y filtrar).
    public var msPreparacion: Double
    public var msModelo: Double
    public var msTotal: Double

    public init(filtro: ResultadoFiltro, msPreparacion: Double = 0, msModelo: Double = 0, msTotal: Double = 0) {
        self.filtro = filtro
        self.msPreparacion = msPreparacion
        self.msModelo = msModelo
        self.msTotal = msTotal
    }
}

public protocol DetectorDeObjetos: AnyObject {
    /// Fija el objeto que se busca (vector de texto, umbral y rango de tamaño) y reinicia el filtro.
    func fijar(_ consulta: ConsultaDeObjeto)
    /// Busca el objeto en un fotograma y aplica el filtro de RF-16.
    func detectar(en frame: ARFrame) async -> ResultadoDeteccion
    /// Sitios que el usuario ha rechazado en esta búsqueda: sus detecciones se ignoran y el objeto
    /// vuelve a estar «sin localizar» (hay que encontrarlo en otro sitio).
    func descartar(_ sitios: SitiosDescartados)
}

/// Sustituto cuando el modelo no está en el paquete de la app: nunca detecta nada.
public final class DetectorNoDisponible: DetectorDeObjetos {
    public init() {}
    public func fijar(_ consulta: ConsultaDeObjeto) {}
    public func descartar(_ sitios: SitiosDescartados) {}
    public func detectar(en frame: ARFrame) async -> ResultadoDeteccion {
        ResultadoDeteccion(filtro: ResultadoFiltro(deteccion: nil, mejorPuntuacion: 0, descartadosPorTamano: 0))
    }
}
