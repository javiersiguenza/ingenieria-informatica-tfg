// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Avisos por voz en español (RF-05). Quién interrumpe a quién lo decide PoliticaDeVoz (pura, con
// pruebas); el ritmo de las frases de guiado lo marca el árbitro.
//
// Una sola voz (D18): sin VoiceOver habla AVSpeechSynthesizer con la velocidad de los ajustes; con
// VoiceOver activo las frases se entregan a VoiceOver como anuncios, con su voz y su velocidad, para
// que la app y el lector de pantalla no hablen a la vez. La prioridad se traduce a la del anuncio:
// peligro → alta (interrumpe y no se deja interrumpir), novedad → normal, rutina → baja.

import AVFoundation
import UIKit

@MainActor
public final class Locutor {
    private let sintetizador = AVSpeechSynthesizer()
    /// Prioridad de la última frase que se mandó decir (vale mientras siga sonando).
    private var prioridadEnCurso = PrioridadDeVoz.rutina
    /// Hay un anuncio de VoiceOver en curso (VoiceOver no permite preguntarlo).
    private var anuncioEnCurso = false
    private var observador: NSObjectProtocol?
    /// Si VoiceOver está activo (se puede sustituir en las pruebas).
    public var voiceOverActivo: () -> Bool = { UIAccessibility.isVoiceOverRunning }

    /// Velocidad elegida por el usuario, de 0 (lenta) a 1 (rápida); 0,5 es la de D09. Con VoiceOver
    /// manda la velocidad de VoiceOver.
    public var velocidad: Double = 0.5

    public init() {
        // Que la voz suene aunque el interruptor de silencio esté activado.
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.duckOthers])
        observador = NotificationCenter.default.addObserver(forName: UIAccessibility.announcementDidFinishNotification,
                                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.anuncioEnCurso = false }
        }
    }

    /// Mientras se escucha al usuario (D07) no se habla: el micrófono recogería la propia voz de la app.
    public var enPausa = false {
        didSet { if enPausa { callar() } }
    }

    public func callar() {
        if sintetizador.isSpeaking { sintetizador.stopSpeaking(at: .immediate) }
    }

    /// Detrás de lo que se esté diciendo, sin interrumpirlo (aclaraciones tras «Buscando…»).
    public func encolar(_ texto: String) {
        if enPausa { return }
        if voiceOverActivo() {
            anunciar(texto, prioridad: .novedad, encolado: true)
            return
        }
        if !sintetizador.isSpeaking { prioridadEnCurso = .novedad }
        sintetizador.speak(frase(texto))
    }

    /// Hay una frase sonando: el tono de guiado baja de volumen para no taparla.
    public var hablando: Bool { sintetizador.isSpeaking || anuncioEnCurso }

    /// Velocidad del sintetizador: 0 → 0,40; 0,5 → 0,55 (la de las pruebas de D09); 1 → 0,70.
    public nonisolated static func tasa(_ velocidad: Double) -> Float {
        Float(0.40 + 0.30 * min(max(velocidad, 0), 1))
    }

    private func frase(_ texto: String) -> AVSpeechUtterance {
        let frase = AVSpeechUtterance(string: texto)
        frase.voice = AVSpeechSynthesisVoice(language: "es-ES")
        frase.rate = Self.tasa(velocidad)
        return frase
    }

    public func decir(_ mensaje: MensajeHablado) {
        if voiceOverActivo() {
            if enPausa { return }
            anunciar(mensaje.texto, prioridad: mensaje.prioridad, encolado: false)
            return
        }
        let enCurso = sintetizador.isSpeaking ? prioridadEnCurso : nil
        switch PoliticaDeVoz.accion(para: mensaje.prioridad, enCurso: enCurso, enPausa: enPausa) {
        case .descartar: return
        case .interrumpirYDecir: sintetizador.stopSpeaking(at: .immediate)
        case .decir: break
        }
        prioridadEnCurso = mensaje.prioridad
        sintetizador.speak(frase(mensaje.texto))
    }

    private func anunciar(_ texto: String, prioridad: PrioridadDeVoz, encolado: Bool) {
        callar()  // por si VoiceOver se activó con una frase propia sonando
        var atribuido = AttributedString(texto)
        atribuido.accessibilitySpeechAnnouncementPriority = Self.prioridadDeAnuncio(prioridad, encolado: encolado)
        anuncioEnCurso = true
        UIAccessibility.post(notification: .announcement, argument: NSAttributedString(atribuido))
    }

    nonisolated static func prioridadDeAnuncio(_ prioridad: PrioridadDeVoz, encolado: Bool) -> AttributeScopes.AccessibilityAttributes.AnnouncementPriorityAttribute.Value {
        switch prioridad {
        case .peligro: return .high
        case .novedad: return encolado ? .low : .default
        case .rutina: return .low
        }
    }
}
