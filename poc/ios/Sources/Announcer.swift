// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Avisos por voz en español, con un tiempo mínimo entre mensajes para no saturar.

import AVFoundation

final class Announcer {
    private let sintetizador = AVSpeechSynthesizer()
    private var ultimoAviso = Date.distantPast
    private let separacionMinima: TimeInterval = 2.5

    init() {
        // Que la voz suene aunque el interruptor de silencio esté activado.
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.duckOthers])
    }

    func decir(_ texto: String, urgente: Bool = false) {
        if !urgente, Date().timeIntervalSince(ultimoAviso) < separacionMinima { return }
        if sintetizador.isSpeaking {
            guard urgente else { return }
            sintetizador.stopSpeaking(at: .immediate)
        }
        let frase = AVSpeechUtterance(string: texto)
        frase.voice = AVSpeechSynthesisVoice(language: "es-ES")
        frase.rate = 0.55
        sintetizador.speak(frase)
        ultimoAviso = Date()
    }

    static func distanciaHablada(_ metros: Float) -> String {
        if metros < 1 {
            return "\(Int((metros * 10).rounded()) * 10) centímetros"
        }
        return String(format: "%.1f metros", metros).replacingOccurrences(of: ".", with: ",")
    }
}
