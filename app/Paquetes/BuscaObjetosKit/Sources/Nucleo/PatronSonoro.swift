// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Guiado sonoro (RF-17, D09): un tono corto que acompaña a cada pulso de vibración. El lado por el
// que suena indica hacia dónde está el objeto (paneo estéreo) y la altura, lo centrado que está (más
// agudo = más centrado). Es síntesis pura (muestras calculadas aquí, con pruebas); la reproducción
// está en Guiado/GuiaSonora.
//
// Limitación conocida: el lado solo se percibe con auriculares o con el móvil en horizontal; con el
// altavoz y el móvil en vertical los dos canales salen por arriba y por abajo. Por eso la altura del
// tono repite la información del centrado y la voz dice el lado.

import Foundation

public enum PatronSonoro {
    /// Medio campo de visión horizontal de la imagen en vertical (rad): el objeto en el borde de la
    /// imagen suena ya por un solo lado. Unos 28,5° en la cámara principal del iPhone.
    public static let semicampoHorizontal: Float = 28.5 * .pi / 180
    /// Tono con el objeto en el borde (o fuera) y en el centro de la imagen (Hz): una octava.
    public static let frecuenciaLateral = 440.0
    public static let frecuenciaCentrada = 880.0
    /// Tono cuando el objeto queda detrás (Hz): más grave que cualquiera de los anteriores.
    public static let frecuenciaDetras = 330.0
    public static let duracionPulso: TimeInterval = 0.05
    public static let frecuenciaDeMuestreo = 44_100.0

    /// Posición lateral del objeto en −1…1 (−1 = borde izquierdo de la imagen o más allá, 0 = centro,
    /// 1 = borde derecho o más allá) a partir del ángulo horizontal (rad, positivo = derecha).
    public static func lateral(azimut: Float) -> Float {
        max(-1, min(1, azimut / semicampoHorizontal))
    }

    /// Lo mismo a partir de la x normalizada del centro de la caja en la imagen vertical (0…1).
    public static func lateral(xNormalizada x: Double) -> Float {
        max(-1, min(1, Float((x - 0.5) * 2)))
    }

    /// 1 = en el centro, 0 = en el borde o fuera.
    public static func centrado(lateral: Float) -> Float { 1 - min(1, abs(lateral)) }

    /// Centrado → frecuencia del tono (Hz), de forma continua y monótona entre las dos constantes.
    public static func frecuencia(centrado: Float, detras: Bool = false) -> Double {
        if detras { return frecuenciaDetras }
        return frecuenciaLateral * pow(frecuenciaCentrada / frecuenciaLateral, Double(max(0, min(1, centrado))))
    }

    /// Ganancia de cada canal para un paneo en −1…1, de potencia constante (izq² + der² = 1).
    public static func ganancias(paneo: Float) -> (izquierda: Float, derecha: Float) {
        let angulo = (max(-1, min(1, paneo)) + 1) * .pi / 4
        return (cos(angulo), sin(angulo))
    }

    /// Notas (frecuencia en Hz y duración en s) de la señal sonora de cada hito: dos notas ascendentes
    /// al localizar, tres al encontrar y dos descendentes al perder el objeto.
    public static func notas(hito: SenalDeHito) -> [(frecuencia: Double, duracion: TimeInterval)] {
        switch hito {
        case .localizado: return [(660, 0.07), (880, 0.09)]
        case .encontrado: return [(660, 0.09), (880, 0.09), (1320, 0.22)]
        case .perdido: return [(440, 0.12), (330, 0.2)]
        case .pregunta: return [(660, 0.1), (990, 0.16)]
        case .terminado: return [(660, 0.08), (880, 0.08), (1100, 0.08), (1320, 0.35)]
        }
    }

    /// Muestras estéreo de un tono con ataque y caída suaves (5 ms) para que no chasquee.
    public static func tono(frecuencia: Double, paneo: Float, duracion: TimeInterval = duracionPulso,
                            volumen: Float = 1, muestreo: Double = frecuenciaDeMuestreo)
        -> (izquierda: [Float], derecha: [Float]) {
        let n = max(1, Int(duracion * muestreo))
        let rampa = max(1, min(n / 2, Int(0.005 * muestreo)))
        let (gi, gd) = ganancias(paneo: paneo)
        var izquierda = [Float](repeating: 0, count: n), derecha = izquierda
        for i in 0..<n {
            let borde = Float(min(i, n - 1 - i))
            let envolvente = borde >= Float(rampa) ? 1 : 0.5 - 0.5 * cos(.pi * borde / Float(rampa))
            let muestra = Float(sin(2 * .pi * frecuencia * Double(i) / muestreo)) * envolvente * volumen
            izquierda[i] = muestra * gi
            derecha[i] = muestra * gd
        }
        return (izquierda, derecha)
    }

    /// Varias notas seguidas, centradas (señales de hito).
    public static func melodia(_ notas: [(frecuencia: Double, duracion: TimeInterval)], volumen: Float = 1,
                               muestreo: Double = frecuenciaDeMuestreo) -> (izquierda: [Float], derecha: [Float]) {
        var izquierda: [Float] = [], derecha: [Float] = []
        for nota in notas {
            let t = tono(frecuencia: nota.frecuencia, paneo: 0, duracion: nota.duracion, volumen: volumen,
                         muestreo: muestreo)
            izquierda += t.izquierda
            derecha += t.derecha
        }
        return (izquierda, derecha)
    }
}
