// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Interacción sin vista (D18): qué hace cada gesto sobre la zona táctil según el momento de la
// búsqueda y qué frase resume el estado cuando el usuario lo pide. Lógica pura con pruebas; la
// aplica la pantalla principal. Guía completa en app/GUIA_INTERACCION.md.
//
// Reglas (validadas en el iPhone con VoiceOver y con la cortina de pantalla):
//  - Toda la pantalla es una única zona táctil: no hay que encontrar ningún botón.
//  - Sin VoiceOver, pocos gestos fijos; ninguno cuenta si empieza en un borde (agarre).
//  - Con VoiceOver, los gestos de siempre de VoiceOver: doble toque, Magic Tap y rotor de acciones.
//  - El doble toque y el Magic Tap hacen siempre lo mismo: hablar. También tras «¿Lo tienes?»: se
//    responde hablando («sí», «todavía no», «no es esto»). Revisión del 2026-11-19: antes confirmaban
//    tras la pregunta, y en una prueba un doble toque para decir «no es esto» terminó la
//    búsqueda como encontrada.
//  - Ningún gesto termina una búsqueda con éxito por accidente: «Lo tengo» es mantener pulsado (o la
//    respuesta a la pregunta), y cancelar se anuncia siempre por voz.

/// Gestos reconocidos en la zona táctil (con un dedo salvo el Magic Tap).
public enum GestoSinVista: String, CaseIterable, Sendable {
    case toque, dobleToque, mantener
    case deslizarArriba, deslizarAbajo, deslizarIzquierda, deslizarDerecha
    /// Doble toque con dos dedos (con VoiceOver es el Magic Tap del sistema).
    case magicTap
    /// «No es esto»: solo como acción del rotor de VoiceOver (sin VoiceOver se dice por voz).
    case noEsEsto
}

/// Lo que necesita saber la interacción del resto de la app.
public struct ContextoDeInteraccion: Equatable, Sendable {
    public var hayBusqueda = false
    /// La app ha preguntado «¿Lo tienes?» (D15).
    public var preguntaPendiente = false
    /// El micrófono está abierto (D07).
    public var escuchando = false
    /// La ruta lenta (D14) está instalada en esta versión.
    public var rutaLentaDisponible = false
    /// El modelo de visión y lenguaje está respondiendo.
    public var rutaLentaOcupada = false
    /// Acaba de terminar una búsqueda como encontrada: «no es esto» aún puede retomarla.
    public var puedeRetomar = false

    public init(hayBusqueda: Bool = false, preguntaPendiente: Bool = false, escuchando: Bool = false,
                rutaLentaDisponible: Bool = false, rutaLentaOcupada: Bool = false, puedeRetomar: Bool = false) {
        self.hayBusqueda = hayBusqueda
        self.preguntaPendiente = preguntaPendiente
        self.escuchando = escuchando
        self.rutaLentaDisponible = rutaLentaDisponible
        self.rutaLentaOcupada = rutaLentaOcupada
        self.puedeRetomar = puedeRetomar
    }
}

public enum AccionDeUsuario: Equatable, Sendable {
    case decirEstado
    case hablar
    case dejarDeEscuchar
    case confirmar
    /// Lo que tiene delante no es el objeto: descartar ese sitio.
    case rechazar
    case cancelar
    case verificar
    case describir
    case ayuda
    /// El gesto no vale ahora: se explica por voz por qué (nunca se queda en silencio).
    case explicar(String)
    /// Gesto ignorado sin decir nada (mientras se escucha, para no tapar al usuario).
    case ignorar
}

public enum InteraccionSinVista {
    public static let sinBusqueda = "No hay ninguna búsqueda en marcha. Toca dos veces y di qué buscas."
    public static let rutaLentaNoInstalada = "La comprobación con el modelo de visión no está instalada en esta versión."
    public static let esperaRutaLenta = "Espera, todavía estoy respondiendo."

    public static func accion(para gesto: GestoSinVista, en c: ContextoDeInteraccion) -> AccionDeUsuario {
        // Con el micrófono abierto solo vale cortarlo: cualquier otro toque taparía la frase.
        if c.escuchando {
            return [.toque, .dobleToque, .magicTap].contains(gesto) ? .dejarDeEscuchar : .ignorar
        }
        switch gesto {
        case .toque:
            return .decirEstado
        case .dobleToque, .magicTap:
            return .hablar
        case .mantener:
            return c.hayBusqueda ? .confirmar : .explicar(sinBusqueda)
        case .deslizarAbajo:
            return c.hayBusqueda ? .cancelar : .explicar(sinBusqueda)
        case .deslizarArriba:
            guard c.rutaLentaDisponible else { return .explicar(rutaLentaNoInstalada) }
            guard c.hayBusqueda else {
                return .explicar("Para comprobar un objeto, primero pide qué buscas. Para que describa lo que hay delante, desliza a la izquierda.")
            }
            return c.rutaLentaOcupada ? .explicar(esperaRutaLenta) : .verificar
        case .deslizarIzquierda:
            guard c.rutaLentaDisponible else { return .explicar(rutaLentaNoInstalada) }
            return c.rutaLentaOcupada ? .explicar(esperaRutaLenta) : .describir
        case .deslizarDerecha:
            return .ayuda
        case .noEsEsto:
            return c.hayBusqueda || c.puedeRetomar ? .rechazar : .explicar(sinBusqueda)
        }
    }

    /// Ayuda hablada (deslizar a la derecha, ajustes y bienvenida). Corta: se escucha en ~20 s.
    /// Con VoiceOver describe el esquema nativo (doble toque, Magic Tap y rotor); sin él, los gestos.
    public static func ayuda(rutaLentaDisponible: Bool, voiceOver: Bool = false) -> String {
        if voiceOver {
            var partes = [
                "En la zona de búsqueda, toca dos veces y di qué buscas, por ejemplo: mis gafas. El Magic Tap, doble toque con dos dedos, hace lo mismo desde cualquier sitio.",
                "Cuando lo tengas en la mano, di: lo tengo, o elige Lo tengo en el rotor de acciones, deslizando hacia arriba o hacia abajo.",
                "En el rotor también están No es esto, si lo que tocas no es el objeto, Cancelar la búsqueda y Dónde está.",
            ]
            if rutaLentaDisponible { partes.append("Y Es esto, para comprobar el objeto, y Qué hay delante, para que lo describa.") }
            partes.append("Los ajustes son el siguiente elemento.")
            return partes.joined(separator: " ")
        }
        var partes = [
            "Toca dos veces en cualquier punto y di qué buscas, por ejemplo: mis gafas.",
            "Un toque: dónde está el objeto.",
            "Mantén pulsado cuando lo tengas en la mano.",
            "Desliza hacia abajo para cancelar.",
            "Si lo que tocas no es el objeto, di: no es esto.",
        ]
        if rutaLentaDisponible {
            partes.append("Desliza hacia arriba para comprobar si es lo que buscas, y a la izquierda para que describa lo que hay delante.")
        }
        partes.append("Desliza a la derecha para repetir esta ayuda. Los ajustes están en la esquina superior derecha.")
        return partes.joined(separator: " ")
    }

    /// Frase que resume el estado (un toque). Primero el peligro, si lo hay; después el objeto.
    /// - Parameter vistoHace: segundos desde la última vez que el detector vio el objeto, si ahora se
    ///   guía con lo que se recuerda (nil = se está viendo, o no se ha visto nunca).
    public static func fraseDeEstado(estado: EstadoBusqueda, nombre: String?, distancia: Float?,
                                     direccion: Direccion?, obstaculo: EstadoObstaculo,
                                     vistoHace: Double? = nil) -> String {
        var partes: [String] = []
        if obstaculo.nivel == .peligro || obstaculo.nivel == .precaucion {
            let que = obstaculo.tipo ?? "obstáculo"
            let donde = obstaculo.distancia.map { " a " + Formatos.distanciaHablada($0) } ?? ""
            partes.append((obstaculo.nivel == .peligro ? "Cuidado, " : "Atención, ") + que + donde + ".")
        }
        guard let nombre, estado != .reposo else {
            partes.append(sinBusqueda)
            return partes.joined(separator: " ")
        }
        let distanciaTexto = distancia.map { " a " + Formatos.distanciaHablada($0) } ?? ""
        let direccionTexto = direccion.map { ", " + $0.hablada } ?? ""
        // Guiando con lo que se recuerda: se dice que no se ve y desde cuándo.
        if let vistoHace, [.guiando, .candidato, .fueraDeEncuadre, .inspeccion].contains(estado) {
            let cuando = vistoHace < 1.5 ? "hace un momento" : "hace \(Int(vistoHace.rounded())) segundos"
            let donde = direccion.map { " " + $0.hablada } ?? ""
            let cuanto = distancia.map { ", a " + Formatos.distanciaHablada($0) } ?? ""
            partes.append("No veo \(nombre) ahora. Lo vi \(cuando)\(donde)\(cuanto). Gira el móvil hacia allí despacio.")
            return partes.joined(separator: " ")
        }
        switch estado {
        case .encontrado:
            partes.append("¿Tienes \(nombre)? Toca dos veces y responde: sí, todavía no, o no es esto.")
        case .verificando:
            partes.append("Estoy comprobando con el modelo de visión, espera.")
        case .guiando, .candidato:
            partes.append("\(primeraMayuscula(nombre))\(distanciaTexto)\(direccionTexto).")
        case .fueraDeEncuadre:
            partes.append("\(primeraMayuscula(nombre))\(distanciaTexto)\(direccionTexto). Gira el móvil hacia ese lado.")
        case .inspeccion:
            partes.append("\(primeraMayuscula(nombre)) muy cerca\(distanciaTexto)\(direccionTexto). Acerca la mano despacio.")
        default:
            partes.append("Buscando \(nombre). Aún no lo veo: mueve el móvil despacio a tu alrededor.")
        }
        return partes.joined(separator: " ")
    }

    static func primeraMayuscula(_ texto: String) -> String {
        texto.prefix(1).uppercased() + texto.dropFirst()
    }
}
