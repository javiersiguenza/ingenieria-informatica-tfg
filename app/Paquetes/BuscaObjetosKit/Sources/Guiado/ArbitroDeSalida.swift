// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Árbitro único de salida (AD-09, arquitectura.md §7): decide qué se comunica en cada instante para
// que obstáculos y guiado no se contradigan. Es lógica pura (sin hardware, con el reloj inyectado) y
// tiene pruebas. Decide cuatro salidas a la vez: vibración, sonido, voz y señal de hito (D09).
//
// Vibración, por prioridad (la primera que se cumple decide):
//   1. Peligro real (pared, puerta, algo pegado a la cámara…) → zumbido de alarma al ritmo máximo.
//   2. Guiado hacia el objeto → toques secos: ritmo según la distancia, intensidad según el centrado.
//      Un obstáculo en precaución se intercala como un zumbido cada segundo, sin cortar el guiado, y
//      el estado desconocido como un toque sordo si se guía con el ancla (se camina sin ver el objeto).
//   3. Sin medida fiable → toque sordo y lento (nunca silencio: RF-06).
//   4. Precaución → zumbido al ritmo de la distancia del obstáculo.
//   5. Camino libre → silencio.
// Sonido (RF-17): solo acompaña al guiado; con peligro real calla para no tapar el aviso.
// Voz (RF-05): entre dos frases de guiado pasan al menos 2 s; lo nuevo (objeto localizado, cambio de
// dirección, «lo tienes delante», «lo he perdido») se dice en cuanto ese plazo lo permite y lo demás
// se repite cada 3 s. Solo el peligro interrumpe (lo aplica PoliticaDeVoz en el locutor). Los hitos
// se señalan al instante con vibración y sonido, aunque la frase tenga que esperar.
// Modo inspección (RF-18, D10): se entra con el objeto a menos de 0,6 m y se sale al alejarse más de
// 0,75 m (histéresis, para que el modo no parpadee en el límite). Dentro, la superficie donde se apoya
// el objeto no es peligro ni se anuncia. Un obstáculo es ese apoyo si cumple tres condiciones:
//   a) no hay nada pegado a la cámara;
//   b) ARKit no lo clasifica como pared, puerta o ventana (mesa, asiento o sin clasificar);
//   c) no sobresale por encima del objeto (Nucleo/ApoyoDelObjeto): una mesa no lo hace; una pared, un
//      mueble alto o una persona sí. Si falta la geometría (sin ancla 3D o sin altura del obstáculo),
//      deciden solo a) y b): la geometría puede devolver un peligro, nunca quitarlo.
// Obstáculo en el camino (2026-11-14): si mientras se guía hay un obstáculo
// delante y el objeto está delante y más lejos, el aviso dice las dos cosas y qué hacer («Cuidado,
// asiento a 40 centímetros en medio del camino. Ratón, justo detrás. Si puedes, apártalo o
// rodéalo.») en vez de repetir «Cuidado, asiento». Se repite como mucho cada 8 s; en precaución se
// dice una vez sin cortar el guiado, en peligro con prioridad de peligro.
// Guiado en pausa (D15): mientras la app pregunta «¿Lo tienes?» el árbitro sigue la pista del objeto
// pero no vibra, no suena ni habla para guiar; los obstáculos se avisan igual que sin búsqueda.

import Foundation
import Nucleo

public struct SalidaHaptica: Equatable, Sendable {
    /// Segundos entre pulsos; nil = sin vibración.
    public var intervalo: TimeInterval?
    public var intensidad: Float
    /// Forma del pulso: distingue guiado, obstáculo y estado desconocido.
    public var patron: PatronDePulso
    /// Pulso de otro tipo que se intercala cada `PatronHaptico.cadenciaIntercalado` sin cortar el ritmo.
    public var intercalado: PatronDePulso?

    public static let silencio = SalidaHaptica(intervalo: nil, intensidad: 0)
    /// Pulso sordo y lento del estado desconocido: distinto del silencio de "camino libre".
    public static let desconocido = SalidaHaptica(intervalo: 1.2, intensidad: 0.4, patron: .suave)

    public init(intervalo: TimeInterval?, intensidad: Float, patron: PatronDePulso = .toque,
                intercalado: PatronDePulso? = nil) {
        self.intervalo = intervalo
        self.intensidad = intensidad
        self.patron = patron
        self.intercalado = intercalado
    }
}

/// Tono que acompaña a cada pulso de guiado (RF-17); el ritmo es el de la vibración.
public struct SalidaSonora: Equatable, Sendable {
    /// Altura del tono (Hz): más agudo cuanto más centrado.
    public var frecuencia: Double
    /// −1 = todo a la izquierda, 1 = todo a la derecha.
    public var paneo: Float

    public init(frecuencia: Double, paneo: Float) {
        self.frecuencia = frecuencia
        self.paneo = paneo
    }
}

/// Quién puede interrumpir a quién al hablar (lo aplica `PoliticaDeVoz`).
public enum PrioridadDeVoz: Int, Sendable, Comparable {
    /// Repetición periódica de algo ya dicho.
    case rutina
    /// Algo que cambia: objeto localizado, otra dirección, encontrado, perdido, precaución, respuestas al usuario.
    case novedad
    /// Obstáculo en peligro: interrumpe siempre.
    case peligro

    public static func < (a: PrioridadDeVoz, b: PrioridadDeVoz) -> Bool { a.rawValue < b.rawValue }
}

public struct MensajeHablado: Equatable, Sendable {
    public var texto: String
    public var prioridad: PrioridadDeVoz

    public init(_ texto: String, prioridad: PrioridadDeVoz = .rutina) {
        self.texto = texto
        self.prioridad = prioridad
    }
}

public struct DecisionDeSalida: Equatable, Sendable {
    /// Vibración que debe sonar ahora (el árbitro siempre la decide entera).
    public var haptica: SalidaHaptica
    /// Tono de guiado que acompaña a cada pulso; nil = sin sonido.
    public var sonido: SalidaSonora?
    public var voz: MensajeHablado?
    /// Cambio de estado que se señala una sola vez con vibración y sonido.
    public var hito: SenalDeHito?
}

public struct ArbitroDeSalida: Sendable {
    /// Distancia a la que empieza el aviso de precaución (m); fija la escala del ritmo de obstáculos.
    public let distanciaPrecaucion: Float
    /// Separación mínima entre frases de guiado (s).
    public let separacionAvisosObjeto: TimeInterval
    public var vozActiva = true
    /// Tono espacial de guiado (RF-17).
    public var sonidoActivo = true
    /// Pregunta «¿Lo tienes?» pendiente (D15): el guiado calla sin olvidar dónde está el objeto.
    public var guiadoEnPausa = false

    /// A esta distancia del objeto (o más) el guiado vibra al ritmo más lento (m).
    public let distanciaGuiadoMaxima: Float = 2.0
    /// RF-18: distancia al objeto por debajo de la cual se entra en modo inspección (m).
    public let distanciaInspeccion: Float = 0.6
    /// Con el objeto más lejos que esto se sale del modo inspección (m).
    public let distanciaSalidaInspeccion: Float = 0.75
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
    /// El objeto está «detrás» del obstáculo si queda al menos esto más lejos (m). La distancia al
    /// obstáculo es horizontal y la del objeto en línea recta: el margen cubre la diferencia de altura.
    public let margenDetrasDelObstaculo: Float = 0.15
    /// Separación mínima entre dos avisos de obstáculo en el camino, salvo que pase a peligro (s).
    public let recordatorioBloqueo: TimeInterval = 8

    /// RF-05: tiempo mínimo entre dos frases de guiado, sean del tipo que sean (s).
    public let separacionMinimaVoz: TimeInterval = 2
    /// Al alejarse esta distancia más allá de `distanciaEncontrado` se puede volver a anunciar (m).
    public let histeresisEncontrado: Float = 0.15
    /// Separación mínima entre dos señales de «localizado» si la detección parpadea (s).
    public let separacionSenales: TimeInterval = 1.5

    /// Hacia dónde se guía ahora: la última detección o, sin ella, el ancla 3D (D08).
    private struct Objetivo: Sendable {
        var direccion: Direccion
        var distancia: Float?
        /// Posición lateral en −1…1 (bordes de la imagen o más allá): da el centrado y el paneo.
        var lateral: Float
    }

    private var obstaculo = EstadoObstaculo()
    private var ultimaDeteccion: Objetivo?
    private var momentoUltimaDeteccion = Date.distantPast
    private var guiando = false
    private var guiandoPorAncla = false
    /// Modo inspección con histéresis (se decide con cada resultado del detector).
    private var inspeccionando = false
    /// Dónde está apoyado el objeto, si se conoce su punto 3D (D10).
    private var apoyo: ApoyoDelObjeto?
    private var ultimaDireccionDicha: Direccion?
    private var encontradoAnunciado = false
    private var encontradoSenalizado = false
    /// El objeto se acaba de ver y aún no se ha podido decir (por la separación mínima entre frases).
    private var localizacionPendiente = false
    private var perdidoPendiente = false
    private var ultimaSenalLocalizado = Date.distantPast
    private var ultimoAvisoObjeto = Date.distantPast
    private var ultimoAvisoObstaculo = Date.distantPast
    private var ultimoTipoAnunciado: String?
    private var ultimoNivelAnunciado: NivelAviso = .libre
    /// Nombre del objeto que se busca, para los avisos de obstáculo en el camino.
    private var nombreObjeto: String?
    private var ultimoAvisoBloqueo = Date.distantPast
    private var nivelBloqueoAnunciado: NivelAviso = .libre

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

    /// Modo inspección: el objeto está (visto o por su ancla) a menos de `distanciaInspeccion`, o
    /// todavía no se ha alejado más de `distanciaSalidaInspeccion`.
    public func enInspeccion(_ ahora: Date = Date()) -> Bool { inspeccionando && guiandoAhora(ahora) }

    /// Punto 3D del objeto y plano sobre el que está (D10); nil si no hay ancla 3D fiable.
    public mutating func fijarApoyo(_ apoyo: ApoyoDelObjeto?) { self.apoyo = apoyo }

    /// En modo inspección, un peligro que puede ser la superficie de apoyo del objeto no cuenta.
    public func esApoyoDelObjeto(_ estado: EstadoObstaculo, ahora: Date) -> Bool {
        enInspeccion(ahora) && estado.nivel == .peligro && puedeSerElApoyo(estado)
    }

    /// Condiciones a), b) y c) de la cabecera, sin mirar el nivel del aviso.
    private func puedeSerElApoyo(_ estado: EstadoObstaculo) -> Bool {
        guard !estado.pegadoACamara,
              estado.tipo == nil || estado.tipo == "mesa" || estado.tipo == "asiento" else { return false }
        guard let apoyo, let cima = estado.alturaCima else { return true }
        return apoyo.explica(cimaDelObstaculo: cima)
    }

    /// El obstáculo está entre el usuario y el objeto que se guía: el objeto se ve delante y más lejos.
    public func estaEnElCamino(_ estado: EstadoObstaculo, ahora: Date) -> Bool {
        guard !guiadoEnPausa, guiandoAhora(ahora), estado.nivel >= .precaucion, !estado.pegadoACamara,
              estado.tipo != "pared", estado.tipo != "ventana",
              let distanciaObstaculo = estado.distancia, let objetivo = ultimaDeteccion,
              objetivo.direccion == .delante, let distanciaObjeto = objetivo.distancia,
              !esApoyoDelObjeto(estado, ahora: ahora) else { return false }
        return distanciaObjeto > distanciaObstaculo + margenDetrasDelObstaculo
    }

    public func peligroReal(_ ahora: Date) -> Bool {
        obstaculo.nivel == .peligro && !esApoyoDelObjeto(obstaculo, ahora: ahora)
    }

    // MARK: - Vibración y sonido

    /// Vibración que corresponde ahora, combinando obstáculos y guiado (prioridades de la cabecera).
    public func haptica(_ ahora: Date) -> SalidaHaptica {
        let ritmoObstaculo = obstaculo.distancia.flatMap {
            PatronHaptico.intervalo(paraDistancia: $0, maxima: distanciaPrecaucion)
        } ?? PatronHaptico.intervaloMinimo
        if peligroReal(ahora) {
            return SalidaHaptica(intervalo: ritmoObstaculo, intensidad: 1.0, patron: .zumbido)
        }
        if !guiadoEnPausa, guiandoAhora(ahora), let d = ultimaDeteccion {
            let distancia = d.distancia ?? distanciaGuiadoMaxima
            let intervalo = PatronHaptico.intervalo(paraDistancia: distancia, maxima: distanciaGuiadoMaxima)
                ?? PatronHaptico.intervaloMaximo
            // Centrado = toque fuerte y seco; hacia un lado = más débil (hay que girar el móvil).
            let intensidad = PatronHaptico.intensidad(paraCentrado: PatronSonoro.centrado(lateral: d.lateral))
            var intercalado: PatronDePulso?
            // En modo inspección la superficie de apoyo tampoco se intercala; lo que sobresale, sí.
            if obstaculo.nivel == .precaucion, !(enInspeccion(ahora) && puedeSerElApoyo(obstaculo)) {
                intercalado = .zumbido
            } else if obstaculo.nivel == .desconocido, guiandoPorAncla {
                intercalado = .suave
            }
            return SalidaHaptica(intervalo: intervalo, intensidad: intensidad, patron: .toque, intercalado: intercalado)
        }
        switch obstaculo.nivel {
        case .desconocido: return .desconocido
        case .precaucion, .peligro: return SalidaHaptica(intervalo: ritmoObstaculo, intensidad: 0.7, patron: .zumbido)
        case .libre: return .silencio
        }
    }

    /// Tono que acompaña a cada pulso: solo mientras se guía y sin un peligro real que avisar.
    public func sonido(_ ahora: Date) -> SalidaSonora? {
        guard sonidoActivo, !guiadoEnPausa, guiandoAhora(ahora), !peligroReal(ahora), let d = ultimaDeteccion else { return nil }
        return SalidaSonora(
            frecuencia: PatronSonoro.frecuencia(centrado: PatronSonoro.centrado(lateral: d.lateral),
                                                detras: d.direccion == .detras),
            paneo: d.lateral)
    }

    private func decision(_ ahora: Date) -> DecisionDeSalida {
        DecisionDeSalida(haptica: haptica(ahora), sonido: sonido(ahora))
    }

    // MARK: - Eventos

    /// Cambio en el estado de obstáculos → vibración y, si procede, aviso hablado.
    public mutating func alCambiarObstaculo(de anterior: EstadoObstaculo, a nuevo: EstadoObstaculo,
                                            ahora: Date = Date()) -> DecisionDeSalida {
        obstaculo = nuevo
        var decision = decision(ahora)
        // Tras un rato en camino libre se olvida el nivel anunciado: al volver a acercarse se avisa de nuevo.
        if nuevo.nivel == .libre, ahora.timeIntervalSince(ultimoAvisoObstaculo) > separacionAvisosObstaculo {
            ultimoNivelAnunciado = .libre
        }
        guard vozActiva else { return decision }
        if nuevo.nivel == .desconocido {
            // Se avisa al entrar en el estado y solo si no se está guiando.
            if anterior.nivel != .desconocido, !guiandoAhora(ahora), let motivo = nuevo.motivo {
                decision.voz = MensajeHablado(motivo, prioridad: .novedad)
            }
            return decision
        }
        guard nuevo.nivel != .libre, !esApoyoDelObjeto(nuevo, ahora: ahora),
              let distancia = nuevo.distancia else { return decision }
        if estaEnElCamino(nuevo, ahora: ahora) {
            decision.voz = avisoDeBloqueo(nuevo, distancia: distancia, ahora: ahora)
            return decision
        }
        if ahora.timeIntervalSince(ultimoAvisoBloqueo) > separacionAvisosObstaculo { nivelBloqueoAnunciado = .libre }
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
        decision.voz = MensajeHablado(texto, prioridad: nuevo.nivel == .peligro ? .peligro : .novedad)
        ultimoAvisoObstaculo = ahora
        if let tipo = nuevo.tipo { ultimoTipoAnunciado = tipo }
        ultimoNivelAnunciado = nuevo.nivel
        return decision
    }

    /// Aviso de obstáculo en el camino hacia el objeto, si toca decirlo ahora.
    private mutating func avisoDeBloqueo(_ estado: EstadoObstaculo, distancia: Float, ahora: Date) -> MensajeHablado? {
        let transcurrido = ahora.timeIntervalSince(ultimoAvisoBloqueo)
        let sube = estado.nivel > nivelBloqueoAnunciado
        guard (sube && transcurrido > 1.5) || transcurrido > recordatorioBloqueo else { return nil }
        let tipo = estado.tipo ?? "obstáculo"
        let pronombre = tipo == "mesa" || tipo == "puerta" ? "la" : "lo"
        let nombre = nombreObjeto.map { "\($0.prefix(1).uppercased())\($0.dropFirst())" } ?? "El objeto"
        let texto = "Cuidado, \(tipo) a \(Formatos.distanciaHablada(distancia)) en medio del camino. "
            + "\(nombre), justo detrás. Si puedes, apárta\(pronombre) o rodéa\(pronombre)."
        ultimoAvisoBloqueo = ahora
        nivelBloqueoAnunciado = estado.nivel
        // El aviso general no debe repetir lo mismo justo después.
        ultimoAvisoObstaculo = ahora
        ultimoTipoAnunciado = estado.tipo ?? ultimoTipoAnunciado
        ultimoNivelAnunciado = max(ultimoNivelAnunciado, estado.nivel)
        return MensajeHablado(texto, prioridad: estado.nivel == .peligro ? .peligro : .novedad)
    }

    /// Resultado del detector en cada fotograma procesado (nil = no se ve el objeto) → vibración,
    /// sonido, frases y señales de hito del guiado.
    ///
    /// - Parameter ancla: posición del ancla 3D respecto al móvil cuando el objeto no se ve (D08);
    ///   mientras exista se sigue guiando con ella y, al caducar, se avisa de que se ha perdido.
    public mutating func alDetectarObjeto(_ deteccion: Deteccion?, ancla: PosicionRelativa? = nil, nombre: String,
                                          ahora: Date = Date()) -> DecisionDeSalida {
        let visto = deteccion.map {
            Objetivo(direccion: $0.direccion, distancia: $0.distancia,
                     lateral: PatronSonoro.lateral(xNormalizada: $0.x + $0.ancho / 2))
        }
        let porAncla = ancla.map {
            Objetivo(direccion: $0.direccion, distancia: $0.distancia, lateral: PatronSonoro.lateral(azimut: $0.azimut))
        }
        guard let objetivo = visto ?? porAncla else { return alNoSaberDondeEsta(ahora) }
        nombreObjeto = nombre

        // Verlo por primera vez, o volver a verlo tras guiar con el ancla, es una novedad.
        let recienVisto = visto != nil && (!guiando || guiandoPorAncla)
        // Dejar de verlo y pasar a guiar con lo que se recuerda también: se dice enseguida que ya no
        // se ve (2026-11-19: «lo veo» y «lo recuerdo» no pueden sonar igual).
        if visto != nil {
            momentoUltimaVista = ahora
            recuerdoAnunciado = false
        }
        // Un parpadeo del detector no es «dejar de verlo»: solo tras `margenRecuerdo` s sin verlo.
        let recordado = visto == nil && ahora.timeIntervalSince(momentoUltimaVista) > Self.margenRecuerdo
        let recienRecordado = recordado && !recuerdoAnunciado
        guiando = true
        guiandoPorAncla = visto == nil
        perdidoPendiente = false
        ultimaDeteccion = objetivo
        momentoUltimaDeteccion = ahora
        if recienVisto || recienRecordado { localizacionPendiente = true }
        if let d = objetivo.distancia {
            if d < distanciaInspeccion { inspeccionando = true }
            else if d > distanciaSalidaInspeccion { inspeccionando = false }
        } else {
            inspeccionando = false
        }

        let encontrado = objetivo.direccion == .delante && (objetivo.distancia.map { $0 < distanciaEncontrado } ?? false)
        if let d = objetivo.distancia, d > distanciaEncontrado + histeresisEncontrado {  // se ha alejado
            encontradoAnunciado = false
            encontradoSenalizado = false
        }
        var decision = decision(ahora)
        guard !peligroReal(ahora), !guiadoEnPausa else { return decision }

        // Los hitos se señalan al instante con vibración y sonido; la frase puede esperar.
        if encontrado, !encontradoSenalizado {
            encontradoSenalizado = true
            decision.hito = .encontrado
        } else if recienVisto, ahora.timeIntervalSince(ultimaSenalLocalizado) >= separacionSenales {
            ultimaSenalLocalizado = ahora
            decision.hito = .localizado
        }

        let transcurrido = ahora.timeIntervalSince(ultimoAvisoObjeto)
        guard vozActiva, transcurrido >= separacionMinimaVoz else { return decision }
        let nombreInicial = "\(nombre.prefix(1).uppercased())\(nombre.dropFirst())"
        let distanciaHablada = objetivo.distancia.map { ", a \(Formatos.distanciaHablada($0))" } ?? ""
        let fraseCompleta = recordado
            ? Self.fraseRecordado(direccion: objetivo.direccion, distancia: objetivo.distancia)
            : "\(nombreInicial), \(objetivo.direccion.hablada)\(distanciaHablada)"
        let cambioDeDireccion = ultimaDireccionDicha != nil && objetivo.direccion != ultimaDireccionDicha
        if encontrado, !encontradoAnunciado {
            encontradoAnunciado = true
            decision.voz = MensajeHablado(recordado ? "Debería estar delante\(distanciaHablada). Extiende la mano."
                                                    : "Lo tienes delante\(distanciaHablada). Extiende la mano.",
                                          prioridad: .novedad)
        } else if localizacionPendiente || cambioDeDireccion {
            decision.voz = MensajeHablado(fraseCompleta, prioridad: .novedad)
        } else if transcurrido > separacionAvisosObjeto {
            decision.voz = MensajeHablado(encontrado && !recordado ? "Delante\(distanciaHablada)" : fraseCompleta)
        }
        if decision.voz != nil {
            if recordado { recuerdoAnunciado = true }
            ultimoAvisoObjeto = ahora
            ultimaDireccionDicha = objetivo.direccion
            localizacionPendiente = false
        }
        return decision
    }

    /// Segundos sin ver el objeto para hablar de él como recordado y no como visto.
    public static let margenRecuerdo: TimeInterval = 1.0
    private var momentoUltimaVista = Date.distantPast
    private var recuerdoAnunciado = false

    /// Guía con lo que se recuerda (ancla 3D sin detección): siempre se dice que ya no se ve.
    public static func fraseRecordado(direccion: Direccion, distancia: Float?) -> String {
        "No lo veo ahora. Lo vi \(direccion.hablada)" + (distancia.map { ", a \(Formatos.distanciaHablada($0))" } ?? "")
    }

    /// Ni detección ni ancla: tras un parpadeo breve se da el objeto por perdido.
    private mutating func alNoSaberDondeEsta(_ ahora: Date) -> DecisionDeSalida {
        var hito: SenalDeHito?
        // Si se guiaba con el ancla y ha caducado, se da por perdido ya; si no, se espera por si es un parpadeo.
        if guiando, guiandoPorAncla || ahora.timeIntervalSince(momentoUltimaDeteccion) > tiempoPerdido {
            guiando = false
            guiandoPorAncla = false
            inspeccionando = false
            apoyo = nil
            ultimaDireccionDicha = nil
            localizacionPendiente = false
            encontradoAnunciado = false
            encontradoSenalizado = false
            ultimaDeteccion = nil
            perdidoPendiente = vozActiva
            hito = .perdido
        }
        var decision = decision(ahora)
        guard !peligroReal(ahora), !guiadoEnPausa else { return decision }
        decision.hito = hito
        if perdidoPendiente, ahora.timeIntervalSince(ultimoAvisoObjeto) >= separacionMinimaVoz {
            perdidoPendiente = false
            if vozActiva {
                decision.voz = MensajeHablado("Lo he perdido, mueve el móvil despacio", prioridad: .novedad)
                ultimoAvisoObjeto = ahora
            }
        }
        return decision
    }

    /// Nueva búsqueda: olvida el objeto anterior.
    ///
    /// - Parameter ahora: momento en que se dice «Buscando…»; la primera frase de guiado respeta la
    ///   separación mínima respecto a ella (la vibración y el sonido no esperan).
    public mutating func reiniciarGuiado(ahora: Date? = nil) {
        momentoUltimaVista = .distantPast
        recuerdoAnunciado = false
        ultimaDeteccion = nil
        momentoUltimaDeteccion = .distantPast
        guiando = false
        guiandoPorAncla = false
        inspeccionando = false
        apoyo = nil
        ultimaDireccionDicha = nil
        localizacionPendiente = false
        perdidoPendiente = false
        encontradoAnunciado = false
        encontradoSenalizado = false
        ultimaSenalLocalizado = .distantPast
        ultimoAvisoObjeto = ahora ?? .distantPast
        nombreObjeto = nil
        guiadoEnPausa = false
        ultimoAvisoBloqueo = .distantPast
        nivelBloqueoAnunciado = .libre
    }
}
