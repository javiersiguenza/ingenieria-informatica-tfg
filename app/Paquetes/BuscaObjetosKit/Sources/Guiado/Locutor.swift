// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Avisos por voz en español con AVSpeechSynthesizer (RF-05). Quién interrumpe a quién lo decide
// PoliticaDeVoz (pura, con pruebas); el ritmo de las frases de guiado lo marca el árbitro.

import AVFoundation

@MainActor
public final class Locutor {
    private let sintetizador = AVSpeechSynthesizer()
    /// Prioridad de la última frase que se mandó decir (vale mientras siga sonando).
    private var prioridadEnCurso = PrioridadDeVoz.rutina

    public init() {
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
        if !sintetizador.isSpeaking { prioridadEnCurso = .novedad }
        sintetizador.speak(frase(texto))
    }

    /// Hay una frase sonando: el tono de guiado baja de volumen para no taparla.
    public var hablando: Bool { sintetizador.isSpeaking }

    private func frase(_ texto: String) -> AVSpeechUtterance {
        let frase = AVSpeechUtterance(string: texto)
        frase.voice = AVSpeechSynthesisVoice(language: "es-ES")
        frase.rate = 0.55
        return frase
    }

    public func decir(_ mensaje: MensajeHablado) {
        let enCurso = sintetizador.isSpeaking ? prioridadEnCurso : nil
        switch PoliticaDeVoz.accion(para: mensaje.prioridad, enCurso: enCurso, enPausa: enPausa) {
        case .descartar: return
        case .interrumpirYDecir: sintetizador.stopSpeaking(at: .immediate)
        case .decir: break
        }
        prioridadEnCurso = mensaje.prioridad
        sintetizador.speak(frase(mensaje.texto))
    }
}
