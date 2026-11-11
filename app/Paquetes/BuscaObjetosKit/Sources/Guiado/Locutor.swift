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

    public func decir(_ mensaje: MensajeHablado) {
        if !mensaje.urgente, Date().timeIntervalSince(ultimoAviso) < separacionMinima { return }
        if sintetizador.isSpeaking {
            guard mensaje.urgente else { return }
            sintetizador.stopSpeaking(at: .immediate)
        }
        let frase = AVSpeechUtterance(string: mensaje.texto)
        frase.voice = AVSpeechSynthesisVoice(language: "es-ES")
        frase.rate = 0.55
        sintetizador.speak(frase)
        ultimoAviso = Date()
    }
}
