// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Contrato de la ruta lenta (RF-07, AD-10; D14): un modelo de visión y lenguaje que responde en el
// dispositivo, bajo demanda, a una pregunta sobre una imagen. Qué se pregunta, qué parte del
// fotograma se recorta y cómo se interpreta la respuesta está en Nucleo/PreguntaVisual.swift.

import CoreImage

/// Respuesta del modelo y lo que ha costado obtenerla.
public struct RespuestaVisual: Sendable, Equatable {
    public var texto: String
    /// Desde que se entrega la imagen hasta el último token (sin la carga del modelo).
    public var milisegundos: Double
    /// Carga del modelo si esta pregunta la ha provocado (la primera), en ms; 0 si ya estaba cargado.
    public var msCarga: Double
    /// Memoria del proceso (phys_footprint) tras responder, en MB: lo que vigila iOS para cerrar la app.
    public var mbProceso: Double
    /// Memoria máxima que ha usado MLX desde que se cargó el modelo, en MB.
    public var mbPicoMLX: Double

    public init(texto: String, milisegundos: Double, msCarga: Double = 0, mbProceso: Double = 0, mbPicoMLX: Double = 0) {
        self.texto = texto
        self.milisegundos = milisegundos
        self.msCarga = msCarga
        self.mbProceso = mbProceso
        self.mbPicoMLX = mbPicoMLX
    }
}

public protocol VerificadorVisual: Sendable {
    /// Nombre corto del modelo, para el diagnóstico y las métricas (p. ej. «smolvlm2-500m-8bit»).
    var nombreModelo: String { get }
    /// Pregunta sobre una imagen ya recortada y en vertical. Carga el modelo si hace falta.
    func preguntar(_ pregunta: String, imagen: CIImage, maxTokens: Int) async throws -> RespuestaVisual
    /// Libera el modelo (aviso de memoria del sistema o la app pasa a segundo plano).
    func liberar() async
}
