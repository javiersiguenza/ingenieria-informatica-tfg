// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Vibración tipo "sensor de aparcamiento": pulsos más rápidos cuanto más cerca.

import CoreHaptics

final class HapticGuide {
    private var motor: CHHapticEngine?
    private var tarea: Task<Void, Never>?

    /// Segundos entre pulsos; nil = sin vibración.
    var intervalo: TimeInterval?
    var intensidad: Float = 1.0

    init() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        motor = try? CHHapticEngine()
        motor?.resetHandler = { [weak self] in try? self?.motor?.start() }
        try? motor?.start()
    }

    func iniciar() {
        tarea?.cancel()
        tarea = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if let intervalo = self.intervalo {
                    self.pulso()
                    try? await Task.sleep(nanoseconds: UInt64(intervalo * 1_000_000_000))
                } else {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
        }
    }

    func detener() {
        tarea?.cancel()
        tarea = nil
    }

    /// Distancia en metros -> intervalo entre pulsos (0,08 s pegado al obstáculo, 0,5 s a 1 m).
    static func intervalo(paraDistancia distancia: Float, maxima: Float) -> TimeInterval? {
        guard distancia < maxima else { return nil }
        let t = max(0, min(1, (distancia - 0.3) / (maxima - 0.3)))
        return 0.08 + TimeInterval(t) * 0.42
    }

    private func pulso() {
        guard let motor else { return }
        let evento = CHHapticEvent(eventType: .hapticTransient, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: intensidad),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.7),
        ], relativeTime: 0)
        guard let patron = try? CHHapticPattern(events: [evento], parameters: []),
              let reproductor = try? motor.makePlayer(with: patron) else { return }
        try? reproductor.start(atTime: CHHapticTimeImmediate)
    }
}
