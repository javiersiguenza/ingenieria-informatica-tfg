// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Tipos de la búsqueda de un objeto: consulta, detección y estados del coordinador (arquitectura.md §6).

/// Objeto que se busca, ya traducido y con su vector de texto (salida del módulo Consulta).
public struct ConsultaDeObjeto: Equatable, Sendable {
    /// Como lo dijo el usuario, para hablarle ("gafas negras").
    public var nombre: String
    /// Texto en inglés con el que se calculó el vector ("black glasses").
    public var textoIngles: String
    /// Vector de texto normalizado que recibe el detector como entrada.
    public var vector: [Float]
    /// Umbral de puntuación calibrado para este objeto (D04).
    public var umbral: Float
    /// Rango plausible del lado mayor del objeto, en metros (filtro de tamaño con LiDAR, RF-16).
    public var rangoTamano: ClosedRange<Float>?

    public init(nombre: String, textoIngles: String, vector: [Float], umbral: Float,
                rangoTamano: ClosedRange<Float>? = nil) {
        self.nombre = nombre
        self.textoIngles = textoIngles
        self.vector = vector
        self.umbral = umbral
        self.rangoTamano = rangoTamano
    }
}

/// Dirección del objeto respecto al usuario, por tercios de la imagen.
public enum Direccion: Sendable, Equatable {
    case izquierda, delante, derecha

    /// x normalizada en la imagen vertical (0 = borde izquierdo, 1 = borde derecho).
    public init(xNormalizada x: Double) {
        switch x {
        case ..<0.33: self = .izquierda
        case 0.66...: self = .derecha
        default: self = .delante
        }
    }

    public var hablada: String {
        switch self {
        case .izquierda: return "a tu izquierda"
        case .delante: return "delante de ti"
        case .derecha: return "a tu derecha"
        }
    }
}

/// Detección ya filtrada del objeto buscado.
public struct Deteccion: Equatable, Sendable {
    /// Caja en coordenadas normalizadas de la imagen vertical (origen arriba a la izquierda).
    public var x, y, ancho, alto: Double
    public var puntuacion: Float
    /// Distancia LiDAR al centro de la caja, en metros.
    public var distancia: Float?

    public init(x: Double, y: Double, ancho: Double, alto: Double, puntuacion: Float, distancia: Float?) {
        self.x = x; self.y = y; self.ancho = ancho; self.alto = alto
        self.puntuacion = puntuacion
        self.distancia = distancia
    }

    public var direccion: Direccion { Direccion(xNormalizada: x + ancho / 2) }
}

/// Estados del coordinador de búsqueda (arquitectura.md, figura A6).
public enum EstadoBusqueda: Equatable, Sendable {
    case reposo
    case escuchando
    case preparando
    case buscando
    case candidato
    case guiando
    case fueraDeEncuadre
    case inspeccion
    case encontrado
    case verificando
}
