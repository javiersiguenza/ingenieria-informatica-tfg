// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Vibración con Core Haptics (RF-04). Migrada de la prueba de concepto; los patrones de guiado
// por cercanía y centrado llegan con D09.

import CoreHaptics
import Foundation

@MainActor
public final class GuiaHaptica {
    private var motor: CHHapticEngine?
    private var tarea: Task<Void, Never>?

    /// Segundos entre pulsos; nil = sin vibración.
    public var intervalo: TimeInterval?
    public var intensidad: Float = 1.0

    public init() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        motor = try? CHHapticEngine()
        motor?.resetHandler = { [weak self] in
            Task { @MainActor in try? self?.motor?.start() }
        }
        try? motor?.start()
    }

    public func aplicar(_ salida: SalidaHaptica) {
        intervalo = salida.intervalo
        intensidad = salida.intensidad
    }

    public func iniciar() {
        tarea?.cancel()
        tarea = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if let intervalo = self.intervalo {
                    self.pulso()
                    try? await Task.sleep(for: .seconds(intervalo))
                } else {
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
    }

    public func detener() {
        tarea?.cancel()
        tarea = nil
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
