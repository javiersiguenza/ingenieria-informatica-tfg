// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Interacción sin vista (D18): qué hace cada gesto sobre la zona táctil según el momento de la
// búsqueda y qué frase resume el estado cuando el usuario lo pide. Lógica pura con pruebas; la
// aplica la pantalla principal. Guía completa en app/GUIA_INTERACCION.md.
//
// Reglas (validadas en el iPhone con VoiceOver y con la cortina de pantalla):
//  - Toda la pantalla es una única zona táctil: no hay que encontrar ningún botón.
//  - Pocos gestos y siempre los mismos, con y sin VoiceOver; ninguno empieza en un borde.
//  - El doble toque y el Magic Tap hacen lo mismo: hablar o, si la app pregunta «¿Lo tienes?», confirmar.
//  - Ningún gesto termina una búsqueda con éxito por accidente: «Lo tengo» es mantener pulsado (o la
//    respuesta a la pregunta), y cancelar se anuncia siempre por voz.

/// Gestos reconocidos en la zona táctil (con un dedo salvo el Magic Tap).
public enum GestoSinVista: String, CaseIterable, Sendable {
    case toque, dobleToque, mantener
    case deslizarArriba, deslizarAbajo, deslizarIzquierda, deslizarDerecha
    /// Doble toque con dos dedos (con VoiceOver es el Magic Tap del sistema).
    case magicTap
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

    public init(hayBusqueda: Bool = false, preguntaPendiente: Bool = false, escuchando: Bool = false,
                rutaLentaDisponible: Bool = false, rutaLentaOcupada: Bool = false) {
        self.hayBusqueda = hayBusqueda
        self.preguntaPendiente = preguntaPendiente
        self.escuchando = escuchando
        self.rutaLentaDisponible = rutaLentaDisponible
        self.rutaLentaOcupada = rutaLentaOcupada
    }
}

public enum AccionDeUsuario: Equatable, Sendable {
    case decirEstado
    case hablar
    case dejarDeEscuchar
    case confirmar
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
            return c.preguntaPendiente ? .confirmar : .hablar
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
        }
    }

    /// Ayuda hablada (deslizar a la derecha y primer arranque). Corta: se escucha entera en ~20 s.
    public static func ayuda(rutaLentaDisponible: Bool) -> String {
        var partes = [
            "Toca dos veces en cualquier punto y di qué buscas, por ejemplo: mis gafas.",
            "Un toque: dónde está el objeto.",
            "Mantén pulsado cuando lo tengas en la mano.",
            "Desliza hacia abajo para cancelar.",
        ]
        if rutaLentaDisponible {
            partes.append("Desliza hacia arriba para comprobar si es lo que buscas, y a la izquierda para que describa lo que hay delante.")
        }
        partes.append("Desliza a la derecha para repetir esta ayuda. Los ajustes están en la esquina superior derecha.")
        return partes.joined(separator: " ")
    }

    /// Frase que resume el estado (un toque). Primero el peligro, si lo hay; después el objeto.
    public static func fraseDeEstado(estado: EstadoBusqueda, nombre: String?, distancia: Float?,
                                     direccion: Direccion?, obstaculo: EstadoObstaculo) -> String {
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
        switch estado {
        case .encontrado:
            partes.append("¿Tienes \(nombre)? Mantén pulsado o toca dos veces para confirmar.")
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
