// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Guiado sonoro (RF-17): reproduce los tonos que sintetiza Nucleo/PatronSonoro con AVAudioEngine. No
// lleva ritmo propio: la guía háptica le pide un tono con cada pulso de guiado. El motor de audio se
// arranca con el primer sonido y se vuelve a arrancar si el sistema lo para (cambio de ruta, o el
// reconocedor de voz al reconfigurar la sesión de audio).

import AVFoundation
import Nucleo

@MainActor
public final class GuiaSonora {
    private let motor = AVAudioEngine()
    private let reproductor = AVAudioPlayerNode()
    private let formato = AVAudioFormat(standardFormatWithSampleRate: PatronSonoro.frecuenciaDeMuestreo, channels: 2)
    private var conectado = false
    /// Volumen de los tonos (0…1) y el que queda mientras la voz habla, para no taparla.
    private let volumen: Float = 0.35
    private let volumenAtenuado: Float = 0.1

    /// Tono del guiado en este momento; nil = sin sonido.
    public var salida: SalidaSonora?
    /// Con el micrófono abierto no se emite nada (el reconocedor lo oiría).
    public var enPausa = false {
        didSet { if enPausa, conectado { reproductor.stop() } }
    }

    public init() {}

    /// Un tono de guiado; lo llama la guía háptica con cada pulso.
    public func pulso(atenuado: Bool) {
        guard let salida, !enPausa else { return }
        reproducir(PatronSonoro.tono(frecuencia: salida.frecuencia, paneo: salida.paneo,
                                     volumen: atenuado ? volumenAtenuado : volumen))
    }

    /// Señal sonora de un cambio de estado (localizado, encontrado, perdido).
    public func senalar(_ hito: SenalDeHito) {
        guard !enPausa else { return }
        reproducir(PatronSonoro.melodia(PatronSonoro.notas(hito: hito), volumen: volumen), sustituyendo: true)
    }

    public func detener() {
        guard conectado else { return }
        reproductor.stop()
        motor.stop()
    }

    private func reproducir(_ muestras: (izquierda: [Float], derecha: [Float]), sustituyendo: Bool = false) {
        guard let formato, arrancar(),
              let buffer = AVAudioPCMBuffer(pcmFormat: formato, frameCapacity: AVAudioFrameCount(muestras.izquierda.count)),
              let canales = buffer.floatChannelData else { return }
        buffer.frameLength = buffer.frameCapacity
        muestras.izquierda.withUnsafeBufferPointer { canales[0].update(from: $0.baseAddress!, count: $0.count) }
        muestras.derecha.withUnsafeBufferPointer { canales[1].update(from: $0.baseAddress!, count: $0.count) }
        // Una señal de hito sustituye a lo que hubiera en cola; los tonos de guiado se encadenan.
        reproductor.scheduleBuffer(buffer, at: nil, options: sustituyendo ? .interrupts : [])
        if !reproductor.isPlaying { reproductor.play() }
    }

    private func arrancar() -> Bool {
        if !conectado {
            motor.attach(reproductor)
            motor.connect(reproductor, to: motor.mainMixerNode, format: formato)
            conectado = true
        }
        if !motor.isRunning {
            motor.prepare()
            do { try motor.start() } catch { return false }
        }
        return true
    }
}
