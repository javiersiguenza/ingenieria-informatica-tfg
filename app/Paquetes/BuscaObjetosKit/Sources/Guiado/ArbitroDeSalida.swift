// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Árbitro único de salida (AD-09, arquitectura.md §7): decide qué se comunica en cada instante para
// que obstáculos y guiado no se contradigan. Es lógica pura (sin hardware) y tiene pruebas.
// Versión inicial con el comportamiento de la prueba de concepto; las reglas de guiado continuo y
// el modo inspección (RF-18) llegan con D09 y D10.

import Foundation
import Nucleo

public struct SalidaHaptica: Equatable, Sendable {
    /// Segundos entre pulsos; nil = sin vibración.
    public var intervalo: TimeInterval?
    public var intensidad: Float

    public static let silencio = SalidaHaptica(intervalo: nil, intensidad: 0)
    /// Pulso suave y lento del estado desconocido: distinto del silencio de "camino libre".
    public static let desconocido = SalidaHaptica(intervalo: 1.2, intensidad: 0.4)

    public init(intervalo: TimeInterval?, intensidad: Float) {
        self.intervalo = intervalo
        self.intensidad = intensidad
    }
}

public struct MensajeHablado: Equatable, Sendable {
    public var texto: String
    public var urgente: Bool

    public init(_ texto: String, urgente: Bool = false) {
        self.texto = texto
        self.urgente = urgente
    }
}

public struct DecisionDeSalida: Equatable, Sendable {
    /// nil = mantener la vibración actual.
    public var haptica: SalidaHaptica?
    public var voz: MensajeHablado?
}

public struct ArbitroDeSalida: Sendable {
    /// Distancia a la que empieza el aviso de precaución (m); fija la escala del ritmo háptico.
    public let distanciaPrecaucion: Float
    /// Separación mínima entre avisos hablados del objeto (s).
    public let separacionAvisosObjeto: TimeInterval

    public var vozActiva = true
    private var ultimoAvisoObjeto = Date.distantPast

    public init(distanciaPrecaucion: Float = 1.0, separacionAvisosObjeto: TimeInterval = 3) {
        self.distanciaPrecaucion = distanciaPrecaucion
        self.separacionAvisosObjeto = separacionAvisosObjeto
    }

    /// Cambio en el estado de obstáculos → vibración y, si procede, aviso hablado.
    public func alCambiarObstaculo(de anterior: EstadoObstaculo, a nuevo: EstadoObstaculo) -> DecisionDeSalida {
        var decision = DecisionDeSalida()
        switch nuevo.nivel {
        case .desconocido:
            decision.haptica = .desconocido
        case .precaucion, .peligro:
            let intervalo = nuevo.distancia.flatMap {
                PatronHaptico.intervalo(paraDistancia: $0, maxima: distanciaPrecaucion)
            } ?? PatronHaptico.intervaloMinimo
            decision.haptica = SalidaHaptica(intervalo: intervalo, intensidad: 1.0)
        case .libre:
            decision.haptica = .silencio
        }

        guard vozActiva else { return decision }
        if nuevo.nivel == .desconocido {
            // Se avisa al entrar en el estado, no en cada fotograma.
            if anterior.nivel != .desconocido, let motivo = nuevo.motivo {
                decision.voz = MensajeHablado(motivo)
            }
            return decision
        }
        guard nuevo.nivel != .libre, let distancia = nuevo.distancia else { return decision }
        let empeora = nuevo.nivel > anterior.nivel
        let cambiaTipo = nuevo.tipo != nil && nuevo.tipo != anterior.tipo
        guard empeora || cambiaTipo else { return decision }
        let que = nuevo.tipo ?? "obstáculo"
        decision.voz = MensajeHablado("Cuidado, \(que) a \(Formatos.distanciaHablada(distancia))",
                                      urgente: nuevo.nivel == .peligro)
        return decision
    }

    /// Nueva detección confirmada del objeto → aviso hablado, salvo que haya peligro (prioridad 1).
    public mutating func alDetectarObjeto(_ deteccion: Deteccion, nombre: String,
                                          obstaculo: EstadoObstaculo, ahora: Date = Date()) -> MensajeHablado? {
        guard vozActiva, obstaculo.nivel != .peligro,
              ahora.timeIntervalSince(ultimoAvisoObjeto) > separacionAvisosObjeto else { return nil }
        var frase = "\(nombre.prefix(1).uppercased())\(nombre.dropFirst()), \(deteccion.direccion.hablada)"
        if let distancia = deteccion.distancia {
            frase += ", a \(Formatos.distanciaHablada(distancia))"
        }
        ultimoAvisoObjeto = ahora
        return MensajeHablado(frase)
    }
}
