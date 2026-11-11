// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Contrato del detector de vocabulario abierto (RF-02). La implementación con YOLOE-26 L en Core ML,
// preparación de imagen con vImage (AD-05) y descarte de fotogramas (AD-06) llega con D02; el filtro
// por umbral, tamaño y k de n (RF-16), con D04 a partir de las piezas de Nucleo/Filtros.swift.

import ARKit
import Nucleo

public protocol DetectorDeObjetos: AnyObject {
    /// Fija el objeto que se busca (vector de texto, umbral y rango de tamaño).
    func fijar(_ consulta: ConsultaDeObjeto)
    /// Busca el objeto en un fotograma; nil si no aparece o no supera los filtros.
    func detectar(en frame: ARFrame) async -> Deteccion?
}

/// Sustituto mientras no hay modelo integrado: nunca detecta nada.
public final class DetectorNoDisponible: DetectorDeObjetos {
    public init() {}
    public func fijar(_ consulta: ConsultaDeObjeto) {}
    public func detectar(en frame: ARFrame) async -> Deteccion? { nil }
}
