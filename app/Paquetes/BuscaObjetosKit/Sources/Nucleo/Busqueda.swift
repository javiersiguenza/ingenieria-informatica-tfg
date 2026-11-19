// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Tipos de la búsqueda de un objeto: consulta, detección y estados del coordinador (arquitectura.md §6).

/// De dónde sale el vector de texto de una consulta. Decide qué se puede guardar en las métricas
/// (RNF-12): solo el nombre de un objeto del diccionario; nunca lo que el usuario describe.
public enum OrigenDeVector: String, Codable, Sendable {
    /// Vector precalculado de un objeto del diccionario.
    case diccionario
    /// Calculado en el dispositivo a partir de una descripción libre o traducida.
    case codificador
    /// Objeto del vocabulario personal del usuario (RF-19).
    case personal
}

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
    /// Por defecto `codificador`: así un olvido nunca hace que se guarde una descripción libre.
    public var origen: OrigenDeVector
    /// El usuario describió cómo es (color, tamaño, material…): tras un rechazo no se le sugiere.
    public var conAtributos = false

    public init(nombre: String, textoIngles: String, vector: [Float], umbral: Float,
                rangoTamano: ClosedRange<Float>? = nil, origen: OrigenDeVector = .codificador) {
        self.nombre = nombre
        self.textoIngles = textoIngles
        self.vector = vector
        self.umbral = umbral
        self.rangoTamano = rangoTamano
        self.origen = origen
    }
}

/// Dirección del objeto respecto al usuario: por tercios de la imagen mientras se ve y por el ángulo
/// horizontal al punto 3D cuando ha salido del encuadre (D08).
public enum Direccion: Sendable, Equatable {
    case izquierda, delante, derecha, detras

    /// Medio ángulo del sector «delante» (rad). El tercio central de la imagen del iPhone abarca
    /// unos ±9,5°; se deja algo más de holgura porque aquí no hay imagen que lo confirme.
    public static let semianguloDelante: Float = 12 * .pi / 180
    /// A partir de este ángulo a cada lado el objeto queda «detrás» (rad).
    public static let anguloDetras: Float = 120 * .pi / 180

    /// Ángulo horizontal respecto a donde apunta el móvil (rad; positivo = a la derecha).
    public init(azimut: Float) {
        switch abs(azimut) {
        case ..<Self.semianguloDelante: self = .delante
        case Self.anguloDetras...: self = .detras
        default: self = azimut > 0 ? .derecha : .izquierda
        }
    }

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
        case .detras: return "detrás de ti"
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
