// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Vocabulario háptico del guiado (RF-04, D09). Todo son funciones puras con pruebas unitarias:
//  - distancia → ritmo, tipo "sensor de aparcamiento" (criterio de aceptación de RF-04);
//  - centrado → intensidad;
//  - qué eventos componen cada pulso y cada señal de hito, para que el guiado, los obstáculos y el
//    estado desconocido se distingan por el tacto y no solo por el ritmo.
// La traducción a Core Haptics está en Guiado/GuiaHaptica.

import Foundation

/// Forma de cada pulso repetido. Se distinguen por el tacto aunque lleven el mismo ritmo.
public enum PatronDePulso: Sendable, Equatable {
    /// Golpe seco y corto: guiado hacia el objeto.
    case toque
    /// Zumbido grave y sostenido: obstáculo.
    case zumbido
    /// Golpe sordo y débil: sin medida fiable (estado desconocido).
    case suave
}

/// Cambios de estado del guiado que se señalan una vez, con vibración y sonido además de la voz.
public enum SenalDeHito: Sendable, Equatable, CaseIterable {
    /// El objeto se acaba de ver (por primera vez o tras guiar con el ancla).
    case localizado
    /// El objeto está delante y al alcance de la mano.
    case encontrado
    /// Se ha dejado de saber dónde está.
    case perdido
    /// La app pregunta «¿Lo tienes?» y pausa el guiado (D15).
    case pregunta
    /// El usuario confirma que tiene el objeto: fin de la búsqueda (D15).
    case terminado
}

/// Un evento háptico elemental, independiente de Core Haptics.
public struct EventoHaptico: Equatable, Sendable {
    /// Segundos desde el inicio del patrón.
    public var tiempo: TimeInterval
    /// 0 = golpe instantáneo; mayor que 0 = vibración sostenida de esa duración (s).
    public var duracion: TimeInterval
    public var intensidad: Float
    /// 0 = grave y sordo, 1 = agudo y seco.
    public var nitidez: Float

    public init(tiempo: TimeInterval = 0, duracion: TimeInterval = 0, intensidad: Float, nitidez: Float) {
        self.tiempo = tiempo
        self.duracion = duracion
        self.intensidad = intensidad
        self.nitidez = nitidez
    }
}

public enum PatronHaptico {
    /// Intervalo entre pulsos en el punto más cercano y a la distancia máxima, en segundos.
    public static let intervaloMinimo: TimeInterval = 0.08

    /// Factor de la intensidad elegida por el usuario (D18): 0 → 0,3 y 1 → 1. Nunca apaga la
    /// vibración, que es la salida principal del guiado (RF-04).
    public static func escala(_ intensidadUsuario: Double) -> Float {
        Float(0.3 + 0.7 * min(max(intensidadUsuario, 0), 1))
    }
    public static let intervaloMaximo: TimeInterval = 0.5
    /// Por debajo de esta distancia el ritmo ya es el máximo.
    public static let distanciaSaturacion: Float = 0.3
    /// Intensidad del guiado con el objeto en el borde de la imagen o fuera de ella.
    public static let intensidadMinimaGuiado: Float = 0.45
    /// Cada cuánto se intercala en el guiado el pulso de un obstáculo en precaución (s).
    public static let cadenciaIntercalado: TimeInterval = 1.0

    /// Distancia en metros → segundos entre pulsos; nil si está más lejos que `maxima` (sin vibración).
    public static func intervalo(paraDistancia distancia: Float, maxima: Float) -> TimeInterval? {
        guard distancia < maxima else { return nil }
        let tramo = max(maxima - distanciaSaturacion, .ulpOfOne)
        let t = max(0, min(1, (distancia - distanciaSaturacion) / tramo))
        return intervaloMinimo + TimeInterval(t) * (intervaloMaximo - intervaloMinimo)
    }

    /// Centrado del objeto (0 = en el borde de la imagen o fuera, 1 = en el centro) → intensidad del
    /// pulso de guiado. Monótona: cuanto más centrado, más fuerte.
    public static func intensidad(paraCentrado centrado: Float) -> Float {
        intensidadMinimaGuiado + (1 - intensidadMinimaGuiado) * max(0, min(1, centrado))
    }

    /// Eventos de un pulso repetido. El toque de guiado se vuelve más seco cuanto más fuerte (más
    /// centrado); el zumbido dura como mucho el 70 % del intervalo para que no se funda con el siguiente.
    public static func eventos(pulso: PatronDePulso, intensidad: Float, intervalo: TimeInterval) -> [EventoHaptico] {
        switch pulso {
        case .toque:
            let centrado = (intensidad - intensidadMinimaGuiado) / (1 - intensidadMinimaGuiado)
            return [EventoHaptico(intensidad: intensidad, nitidez: 0.35 + 0.6 * max(0, min(1, centrado)))]
        case .zumbido:
            return [EventoHaptico(duracion: min(0.12, intervalo * 0.7), intensidad: intensidad, nitidez: 0.1)]
        case .suave:
            return [EventoHaptico(intensidad: intensidad, nitidez: 0.1)]
        }
    }

    /// Eventos de cada señal de hito: dos toques (localizado), tres toques crecientes y un zumbido
    /// (encontrado), un zumbido largo y débil (perdido), dos toques medios y
    /// separados (pregunta) y un toque fuerte seguido de un zumbido largo (terminado).
    public static func eventos(hito: SenalDeHito) -> [EventoHaptico] {
        switch hito {
        case .localizado:
            return [EventoHaptico(tiempo: 0, intensidad: 0.8, nitidez: 1),
                    EventoHaptico(tiempo: 0.12, intensidad: 1, nitidez: 1)]
        case .encontrado:
            return [EventoHaptico(tiempo: 0, intensidad: 0.6, nitidez: 0.9),
                    EventoHaptico(tiempo: 0.1, intensidad: 0.8, nitidez: 0.9),
                    EventoHaptico(tiempo: 0.2, intensidad: 1, nitidez: 0.9),
                    EventoHaptico(tiempo: 0.32, duracion: 0.35, intensidad: 1, nitidez: 0.5)]
        case .perdido:
            return [EventoHaptico(tiempo: 0, duracion: 0.5, intensidad: 0.5, nitidez: 0)]
        case .pregunta:
            return [EventoHaptico(tiempo: 0, intensidad: 0.7, nitidez: 0.6),
                    EventoHaptico(tiempo: 0.25, intensidad: 0.7, nitidez: 0.6)]
        case .terminado:
            return [EventoHaptico(tiempo: 0, intensidad: 1, nitidez: 1),
                    EventoHaptico(tiempo: 0.15, duracion: 0.6, intensidad: 1, nitidez: 0.3)]
        }
    }

    /// Duración total de un patrón (s): mientras suena una señal de hito no se dan pulsos repetidos.
    public static func duracion(_ eventos: [EventoHaptico]) -> TimeInterval {
        eventos.map { $0.tiempo + $0.duracion }.max() ?? 0
    }
}
