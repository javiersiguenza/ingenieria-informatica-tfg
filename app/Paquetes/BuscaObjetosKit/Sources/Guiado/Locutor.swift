// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Avisos por voz en español con AVSpeechSynthesizer (RF-05). Migrado de la prueba de concepto:
// separación mínima entre mensajes y los urgentes interrumpen.

import AVFoundation

@MainActor
public final class Locutor {
    private let sintetizador = AVSpeechSynthesizer()
    private var ultimoAviso = Date.distantPast
    private let separacionMinima: TimeInterval

    public init(separacionMinima: TimeInterval = 2.5) {
        self.separacionMinima = separacionMinima
        // Que la voz suene aunque el interruptor de silencio esté activado.
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.duckOthers])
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
        sintetizador.speak(frase(texto))
        ultimoAviso = Date()
    }

    private func frase(_ texto: String) -> AVSpeechUtterance {
        let frase = AVSpeechUtterance(string: texto)
        frase.voice = AVSpeechSynthesisVoice(language: "es-ES")
        frase.rate = 0.55
        return frase
    }

    public func decir(_ mensaje: MensajeHablado) {
        if enPausa { return }
        if !mensaje.urgente, Date().timeIntervalSince(ultimoAviso) < separacionMinima { return }
        if sintetizador.isSpeaking {
            guard mensaje.urgente else { return }
            sintetizador.stopSpeaking(at: .immediate)
        }
        sintetizador.speak(frase(mensaje.texto))
        ultimoAviso = Date()
    }
}
