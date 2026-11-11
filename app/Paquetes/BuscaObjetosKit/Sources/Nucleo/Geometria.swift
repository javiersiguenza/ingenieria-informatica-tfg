// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Conversiones de coordenadas entre el sensor de la cámara (horizontal), la imagen en vertical que
// ve el detector (letterbox 640 × 640) y la pantalla. Funciones puras con pruebas: un error aquí
// desplaza la caja, la profundidad que se mide y la dirección que se anuncia.

/// Imagen en vertical encajada en un cuadrado manteniendo la proporción y centrada (letterbox).
public struct Letterbox: Equatable, Sendable {
    public let lado: Int
    public let anchoEscalado: Int
    public let altoEscalado: Int
    public let margenX: Int
    public let margenY: Int

    /// - Parameters: ancho y alto de la imagen en vertical (para el sensor de 1920 × 1440, 1440 × 1920).
    public init(ancho: Int, alto: Int, lado: Int = 640) {
        self.lado = lado
        let escala = Double(lado) / Double(max(ancho, alto))
        // Dimensiones pares: la conversión YCbCr 4:2:0 trabaja por parejas de píxeles.
        anchoEscalado = min(lado, Int((Double(ancho) * escala / 2).rounded()) * 2)
        altoEscalado = min(lado, Int((Double(alto) * escala / 2).rounded()) * 2)
        margenX = (lado - anchoEscalado) / 2
        margenY = (lado - altoEscalado) / 2
    }

    /// Punto en píxeles del cuadrado → coordenadas normalizadas de la imagen en vertical.
    public func normalizado(x: Float, y: Float) -> (x: Double, y: Double) {
        ((Double(x) - Double(margenX)) / Double(anchoEscalado),
         (Double(y) - Double(margenY)) / Double(altoEscalado))
    }

    /// Caja (centro, ancho, alto) en píxeles del cuadrado → caja normalizada (esquina superior izquierda).
    public func cajaNormalizada(cx: Float, cy: Float, ancho: Float, alto: Float)
        -> (x: Double, y: Double, ancho: Double, alto: Double) {
        let esquina = normalizado(x: cx - ancho / 2, y: cy - alto / 2)
        return (esquina.x, esquina.y, Double(ancho) / Double(anchoEscalado), Double(alto) / Double(altoEscalado))
    }
}

public enum Orientacion {
    /// Imagen en vertical (normalizada) → sensor (normalizado). El sensor está en horizontal y la
    /// imagen vertical se obtiene girándolo 90° en el sentido de las agujas del reloj.
    public static func retratoASensor(x: Double, y: Double) -> (x: Double, y: Double) {
        (y, 1 - x)
    }
}

/// La vista de cámara de ARKit rellena la pantalla recortando lo que sobra (aspect fill).
public enum AspectFill {
    /// Punto normalizado de la imagen (ancho × alto) → punto en la vista (puntos de pantalla).
    public static func aVista(x: Double, y: Double, anchoImagen: Double, altoImagen: Double,
                              anchoVista: Double, altoVista: Double) -> (x: Double, y: Double) {
        let escala = max(anchoVista / anchoImagen, altoVista / altoImagen)
        let desplazamientoX = (anchoImagen * escala - anchoVista) / 2
        let desplazamientoY = (altoImagen * escala - altoVista) / 2
        return (x * anchoImagen * escala - desplazamientoX, y * altoImagen * escala - desplazamientoY)
    }
}
