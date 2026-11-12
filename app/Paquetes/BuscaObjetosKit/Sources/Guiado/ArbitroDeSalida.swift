// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Árbitro único de salida (AD-09, arquitectura.md §7): decide qué se comunica en cada instante para
// que obstáculos y guiado no se contradigan. Es lógica pura (sin hardware, con el reloj inyectado) y
// tiene pruebas. Prioridades de la vibración:
//   1. Peligro real (pared, puerta, algo pegado a la cámara…) → alarma.
//   2. Guiado hacia el objeto → ritmo según su distancia, intensidad según lo centrado que esté.
//   3. Sin medida fiable → pulso suave (nunca silencio: RF-06).
//   4. Precaución → ritmo según la distancia del obstáculo.
//   5. Camino libre → silencio.
// Modo inspección (RF-18, versión mínima): con el objeto a menos de 0,6 m, la superficie donde se
// apoya (mesa, asiento o sin clasificar) no es peligro. El modo completo con la geometría del plano
// llega con D10; la voz con prioridades finas y el sonido espacial, con D09.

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
    /// Vibración que debe sonar ahora (el árbitro siempre la decide entera).
    public var haptica: SalidaHaptica
    public var voz: MensajeHablado?
}

public struct ArbitroDeSalida: Sendable {
    /// Distancia a la que empieza el aviso de precaución (m); fija la escala del ritmo de obstáculos.
    public let distanciaPrecaucion: Float
    /// Separación mínima entre frases de guiado (s).
    public let separacionAvisosObjeto: TimeInterval
    public var vozActiva = true

    /// A esta distancia del objeto (o más) el guiado vibra al ritmo más lento (m).
    public let distanciaGuiadoMaxima: Float = 2.0
    /// RF-18: distancia al objeto por debajo de la cual se entra en modo inspección (m).
    public let distanciaInspeccion: Float = 0.6
    /// Objeto a menos de esta distancia y centrado → "lo tienes delante" (m, figura A6).
    public let distanciaEncontrado: Float = 0.3
    /// Se considera que se sigue guiando hasta este tiempo después de la última detección (s).
    public let graciaGuiado: TimeInterval = 1.5
    /// Sin ver el objeto durante este tiempo tras guiar, se avisa de que se ha perdido (s).
    public let tiempoPerdido: TimeInterval = 2.5
    /// Separación mínima entre avisos del mismo obstáculo, salvo que pase a peligro (s).
    public let separacionAvisosObstaculo: TimeInterval = 4
    /// Pasado este tiempo sin avisar, se recuerda el obstáculo aunque sea el mismo (s).
    public let recordatorioObstaculo: TimeInterval = 10

    /// Separación mínima entre frases cuando cambia la dirección del ancla (s).
    public let separacionCambioDireccion: TimeInterval = 1.5

    /// Hacia dónde se guía ahora: la última detección o, sin ella, el ancla 3D (D08).
    private struct Objetivo: Sendable {
        var direccion: Direccion
        var distancia: Float?
    }

    private var obstaculo = EstadoObstaculo()
    private var ultimaDeteccion: Objetivo?
    private var momentoUltimaDeteccion = Date.distantPast
    private var guiando = false
    private var guiandoPorAncla = false
    private var ultimaDireccionAncla: Direccion?
    private var encontradoAnunciado = false
    private var ultimoAvisoObjeto = Date.distantPast
    private var ultimoAvisoObstaculo = Date.distantPast
    private var ultimoTipoAnunciado: String?
    private var ultimoNivelAnunciado: NivelAviso = .libre

    public init(distanciaPrecaucion: Float = 1.0, separacionAvisosObjeto: TimeInterval = 3) {
        self.distanciaPrecaucion = distanciaPrecaucion
        self.separacionAvisosObjeto = separacionAvisosObjeto
    }

    // MARK: - Consultas

    /// Hay una detección reciente del objeto que se busca, o su ancla 3D sigue viva.
    public func guiandoAhora(_ ahora: Date) -> Bool {
        ultimaDeteccion != nil && ahora.timeIntervalSince(momentoUltimaDeteccion) <= graciaGuiado
    }

    /// Se está guiando con el ancla 3D porque el objeto no se ve en la imagen.
    public func guiandoConAncla(_ ahora: Date) -> Bool { guiandoPorAncla && guiandoAhora(ahora) }

    /// Modo inspección: el objeto está (visto o por su ancla) a menos de `distanciaInspeccion`.
    public func enInspeccion(_ ahora: Date = Date()) -> Bool {
        guard guiandoAhora(ahora), let d = ultimaDeteccion?.distancia else { return false }
        return d < distanciaInspeccion
    }

    /// En modo inspección, un peligro que puede ser la superficie de apoyo del objeto no cuenta.
    func esApoyoDelObjeto(_ estado: EstadoObstaculo, ahora: Date) -> Bool {
        guard enInspeccion(ahora), estado.nivel == .peligro, !estado.pegadoACamara else { return false }
        return estado.tipo == nil || estado.tipo == "mesa" || estado.tipo == "asiento"
    }

    func peligroReal(_ ahora: Date) -> Bool {
        obstaculo.nivel == .peligro && !esApoyoDelObjeto(obstaculo, ahora: ahora)
    }

    // MARK: - Vibración

    /// Vibración que corresponde ahora, combinando obstáculos y guiado (prioridades de la cabecera).
    public func haptica(_ ahora: Date) -> SalidaHaptica {
        let ritmoObstaculo = obstaculo.distancia.flatMap {
            PatronHaptico.intervalo(paraDistancia: $0, maxima: distanciaPrecaucion)
        } ?? PatronHaptico.intervaloMinimo
        if peligroReal(ahora) {
            return SalidaHaptica(intervalo: ritmoObstaculo, intensidad: 1.0)
        }
        if guiandoAhora(ahora), let d = ultimaDeteccion {
            let distancia = d.distancia ?? distanciaGuiadoMaxima
            let intervalo = PatronHaptico.intervalo(paraDistancia: distancia, maxima: distanciaGuiadoMaxima)
                ?? PatronHaptico.intervaloMaximo
            // Centrado = vibración fuerte; hacia un lado = más débil (hay que girar el móvil).
            return SalidaHaptica(intervalo: intervalo, intensidad: d.direccion == .delante ? 1.0 : 0.55)
        }
        switch obstaculo.nivel {
        case .desconocido: return .desconocido
        case .precaucion, .peligro: return SalidaHaptica(intervalo: ritmoObstaculo, intensidad: 1.0)
        case .libre: return .silencio
        }
    }

    // MARK: - Eventos

    /// Cambio en el estado de obstáculos → vibración y, si procede, aviso hablado.
    public mutating func alCambiarObstaculo(de anterior: EstadoObstaculo, a nuevo: EstadoObstaculo,
                                            ahora: Date = Date()) -> DecisionDeSalida {
        obstaculo = nuevo
        var decision = DecisionDeSalida(haptica: haptica(ahora))
        // Tras un rato en camino libre se olvida el nivel anunciado: al volver a acercarse se avisa de nuevo.
        if nuevo.nivel == .libre, ahora.timeIntervalSince(ultimoAvisoObstaculo) > separacionAvisosObstaculo {
            ultimoNivelAnunciado = .libre
        }
        guard vozActiva else { return decision }
        if nuevo.nivel == .desconocido {
            // Se avisa al entrar en el estado y solo si no se está guiando.
            if anterior.nivel != .desconocido, !guiandoAhora(ahora), let motivo = nuevo.motivo {
                decision.voz = MensajeHablado(motivo)
            }
            return decision
        }
        guard nuevo.nivel != .libre, !esApoyoDelObjeto(nuevo, ahora: ahora),
              let distancia = nuevo.distancia else { return decision }
        // Mientras se guía, la precaución no se dice: solo el peligro interrumpe el guiado.
        if guiandoAhora(ahora), nuevo.nivel != .peligro { return decision }
        let transcurrido = ahora.timeIntervalSince(ultimoAvisoObstaculo)
        let tipoNuevo = nuevo.tipo != nil && nuevo.tipo != ultimoTipoAnunciado
        // Solo cuenta lo que es nuevo respecto a lo último que se dijo, no respecto al fotograma anterior.
        let sube = nuevo.nivel > ultimoNivelAnunciado
        let anunciar = (tipoNuevo && transcurrido > 1)
            || (sube && nuevo.nivel == .peligro && transcurrido > 1.5)
            || (sube && transcurrido > separacionAvisosObstaculo)
            || transcurrido > recordatorioObstaculo
        guard anunciar else { return decision }
        let texto = nuevo.pegadoACamara
            ? "Cuidado, algo pegado a la cámara"
            : "Cuidado, \(nuevo.tipo ?? ultimoTipoAnunciado ?? "obstáculo") a \(Formatos.distanciaHablada(distancia))"
        decision.voz = MensajeHablado(texto, urgente: nuevo.nivel == .peligro)
        ultimoAvisoObstaculo = ahora
        if let tipo = nuevo.tipo { ultimoTipoAnunciado = tipo }
        ultimoNivelAnunciado = nuevo.nivel
        return decision
    }

    /// Resultado del detector en cada fotograma procesado (nil = no se ve el objeto) → vibración de
    /// guiado y frases: dirección y distancia cada pocos segundos, "lo tienes delante" al llegar y
    /// "lo he perdido" si deja de verse.
    ///
    /// - Parameter ancla: posición del ancla 3D respecto al móvil cuando el objeto no se ve (D08);
    ///   mientras exista se sigue guiando con ella y, al caducar, se avisa de que se ha perdido.
    public mutating func alDetectarObjeto(_ deteccion: Deteccion?, ancla: PosicionRelativa? = nil, nombre: String,
                                          ahora: Date = Date()) -> DecisionDeSalida {
        let nombreInicial = "\(nombre.prefix(1).uppercased())\(nombre.dropFirst())"
        guard let deteccion else {
            if let ancla {
                guiando = true
                guiandoPorAncla = true
                ultimaDeteccion = Objetivo(direccion: ancla.direccion, distancia: ancla.distancia)
                momentoUltimaDeteccion = ahora
                var decision = DecisionDeSalida(haptica: haptica(ahora))
                guard vozActiva, !peligroReal(ahora) else { return decision }
                let cambio = ancla.direccion != ultimaDireccionAncla
                let transcurrido = ahora.timeIntervalSince(ultimoAvisoObjeto)
                if (cambio && transcurrido > separacionCambioDireccion) || transcurrido > separacionAvisosObjeto {
                    decision.voz = MensajeHablado(
                        "\(nombreInicial), \(ancla.direccion.hablada), a \(Formatos.distanciaHablada(ancla.distancia))",
                        urgente: cambio)
                    ultimaDireccionAncla = ancla.direccion
                    ultimoAvisoObjeto = ahora
                }
                return decision
            }
            var decision = DecisionDeSalida(haptica: haptica(ahora))
            // Si se guiaba con el ancla y ha caducado, se dice ya; si no, se espera por si es un parpadeo.
            if guiando, guiandoPorAncla || ahora.timeIntervalSince(momentoUltimaDeteccion) > tiempoPerdido {
                guiando = false
                guiandoPorAncla = false
                ultimaDireccionAncla = nil
                encontradoAnunciado = false
                ultimaDeteccion = nil
                decision.haptica = haptica(ahora)
                if vozActiva, !peligroReal(ahora) {
                    decision.voz = MensajeHablado("Lo he perdido, mueve el móvil despacio")
                }
            }
            return decision
        }
        // Volver a verlo tras guiar con el ancla también se dice enseguida.
        let reencontrado = !guiando || guiandoPorAncla
        guiando = true
        guiandoPorAncla = false
        ultimaDireccionAncla = nil
        ultimaDeteccion = Objetivo(direccion: deteccion.direccion, distancia: deteccion.distancia)
        momentoUltimaDeteccion = ahora
        var decision = DecisionDeSalida(haptica: haptica(ahora))
        guard vozActiva, !peligroReal(ahora) else { return decision }

        let distancia = deteccion.distancia
        let encontrado = deteccion.direccion == .delante && (distancia.map { $0 < distanciaEncontrado } ?? false)
        if let distancia, distancia > distanciaEncontrado + 0.15 { encontradoAnunciado = false }  // se ha alejado
        let distanciaHablada = distancia.map { ", a \(Formatos.distanciaHablada($0))" } ?? ""
        if encontrado, !encontradoAnunciado {
            encontradoAnunciado = true
            decision.voz = MensajeHablado("Lo tienes delante\(distanciaHablada). Extiende la mano.", urgente: true)
        } else if reencontrado || ahora.timeIntervalSince(ultimoAvisoObjeto) > separacionAvisosObjeto {
            let frase = encontrado
                ? "Delante\(distanciaHablada)"
                : "\(nombreInicial), \(deteccion.direccion.hablada)\(distanciaHablada)"
            decision.voz = MensajeHablado(frase, urgente: reencontrado)
        }
        if decision.voz != nil { ultimoAvisoObjeto = ahora }
        return decision
    }

    /// Nueva búsqueda: olvida el objeto anterior.
    public mutating func reiniciarGuiado() {
        ultimaDeteccion = nil
        momentoUltimaDeteccion = .distantPast
        guiando = false
        guiandoPorAncla = false
        ultimaDireccionAncla = nil
        encontradoAnunciado = false
        ultimoAvisoObjeto = .distantPast
    }
}
