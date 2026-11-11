// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Árbitro único de salida (AD-09, arquitectura.md §7): decide qué se comunica en cada instante para
// que obstáculos y guiado no se contradigan. Es lógica pura (sin hardware) y tiene pruebas.
// Incluye memoria de lo ya anunciado (la clasificación de ARKit parpadea entre «mesa» y sin clasificar,
// y el nivel entre precaución y peligro) y una versión mínima del modo inspección (RF-18): con el
// objeto a menos de 0,6 m, la superficie donde se apoya no cuenta como peligro. El guiado continuo y
// el modo inspección completo (geometría del plano) llegan con D09 y D10.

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

    /// RF-18: distancia al objeto por debajo de la cual se entra en modo inspección (m).
    public let distanciaInspeccion: Float = 0.6
    /// El modo inspección dura este tiempo tras la última detección cercana (las detecciones parpadean).
    public let graciaInspeccion: TimeInterval = 1.5
    /// Por debajo de esta distancia hay algo pegado a la cámara: es peligro siempre (fallo seguro).
    public let distanciaPegado: Float = 0.15
    /// Separación mínima entre avisos del mismo obstáculo, salvo que pase a peligro (s).
    public let separacionAvisosObstaculo: TimeInterval = 4
    /// Pasado este tiempo sin avisar, se recuerda el obstáculo aunque sea el mismo (s).
    public let recordatorioObstaculo: TimeInterval = 10

    private var ultimoAvisoObjeto = Date.distantPast
    private var ultimoObjetoCercano = Date.distantPast
    private var ultimoAvisoObstaculo = Date.distantPast
    private var ultimoTipoAnunciado: String?
    private var ultimoNivelAnunciado: NivelAviso = .libre

    public init(distanciaPrecaucion: Float = 1.0, separacionAvisosObjeto: TimeInterval = 3) {
        self.distanciaPrecaucion = distanciaPrecaucion
        self.separacionAvisosObjeto = separacionAvisosObjeto
    }

    /// Modo inspección: el objeto buscado se ha detectado hace poco a menos de \(distanciaInspeccion).
    public func enInspeccion(_ ahora: Date = Date()) -> Bool {
        ahora.timeIntervalSince(ultimoObjetoCercano) <= graciaInspeccion
    }

    /// En modo inspección, un peligro que puede ser la superficie de apoyo del objeto (mesa, asiento o
    /// sin clasificar, que es lo habitual al apuntar de cerca) no cuenta; pared, puerta o algo pegado a
    /// la cámara sí.
    func esApoyoDelObjeto(_ estado: EstadoObstaculo, ahora: Date) -> Bool {
        guard enInspeccion(ahora), estado.nivel == .peligro,
              let distancia = estado.distancia, distancia >= distanciaPegado else { return false }
        return estado.tipo == nil || estado.tipo == "mesa" || estado.tipo == "asiento"
    }

    /// Cambio en el estado de obstáculos → vibración y, si procede, aviso hablado.
    public mutating func alCambiarObstaculo(de anterior: EstadoObstaculo, a nuevo: EstadoObstaculo,
                                            ahora: Date = Date()) -> DecisionDeSalida {
        var decision = DecisionDeSalida()
        let apoyo = esApoyoDelObjeto(nuevo, ahora: ahora)
        switch nuevo.nivel {
        case .desconocido:
            decision.haptica = .desconocido
        case .precaucion, .peligro:
            let intervalo = nuevo.distancia.flatMap {
                PatronHaptico.intervalo(paraDistancia: $0, maxima: distanciaPrecaucion)
            } ?? PatronHaptico.intervaloMinimo
            // La superficie de apoyo vibra suave para no tapar el guiado hacia el objeto.
            decision.haptica = SalidaHaptica(intervalo: apoyo ? max(intervalo, 0.3) : intervalo,
                                             intensidad: apoyo ? 0.5 : 1.0)
        case .libre:
            decision.haptica = .silencio
        }

        // Tras un rato en camino libre se olvida el nivel anunciado: al volver a acercarse se avisa de nuevo.
        if nuevo.nivel == .libre, ahora.timeIntervalSince(ultimoAvisoObstaculo) > separacionAvisosObstaculo {
            ultimoNivelAnunciado = .libre
        }
        guard vozActiva else { return decision }
        if nuevo.nivel == .desconocido {
            // Se avisa al entrar en el estado, no en cada fotograma.
            if anterior.nivel != .desconocido, let motivo = nuevo.motivo {
                decision.voz = MensajeHablado(motivo)
            }
            return decision
        }
        guard nuevo.nivel != .libre, !apoyo, let distancia = nuevo.distancia else { return decision }
        let transcurrido = ahora.timeIntervalSince(ultimoAvisoObstaculo)
        let tipoNuevo = nuevo.tipo != nil && nuevo.tipo != ultimoTipoAnunciado
        // Solo cuenta lo que es nuevo respecto a lo último que se dijo, no respecto al fotograma anterior.
        let sube = nuevo.nivel > ultimoNivelAnunciado
        let anunciar = (tipoNuevo && transcurrido > 1)
            || (sube && nuevo.nivel == .peligro && transcurrido > 1.5)
            || (sube && transcurrido > separacionAvisosObstaculo)
            || transcurrido > recordatorioObstaculo
        guard anunciar else { return decision }
        let que = nuevo.tipo ?? ultimoTipoAnunciado ?? "obstáculo"
        decision.voz = MensajeHablado("Cuidado, \(que) a \(Formatos.distanciaHablada(distancia))",
                                      urgente: nuevo.nivel == .peligro)
        ultimoAvisoObstaculo = ahora
        if let tipo = nuevo.tipo { ultimoTipoAnunciado = tipo }
        ultimoNivelAnunciado = nuevo.nivel
        return decision
    }

    /// Nueva detección confirmada del objeto → aviso hablado, salvo que haya un peligro real (prioridad 1).
    public mutating func alDetectarObjeto(_ deteccion: Deteccion, nombre: String,
                                          obstaculo: EstadoObstaculo, ahora: Date = Date()) -> MensajeHablado? {
        if let d = deteccion.distancia, d < distanciaInspeccion { ultimoObjetoCercano = ahora }
        let bloquea = obstaculo.nivel == .peligro && !esApoyoDelObjeto(obstaculo, ahora: ahora)
        guard vozActiva, !bloquea,
              ahora.timeIntervalSince(ultimoAvisoObjeto) > separacionAvisosObjeto else { return nil }
        var frase = "\(nombre.prefix(1).uppercased())\(nombre.dropFirst()), \(deteccion.direccion.hablada)"
        if let distancia = deteccion.distancia {
            frase += ", a \(Formatos.distanciaHablada(distancia))"
        }
        ultimoAvisoObjeto = ahora
        return MensajeHablado(frase)
    }
}
