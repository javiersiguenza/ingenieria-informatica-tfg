// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Vibración con Core Haptics (RF-04). Reproduce lo que decide el árbitro: un pulso repetido (toque
// de guiado, zumbido de obstáculo o toque sordo de «desconocido»), un pulso de otro tipo intercalado
// y las señales de hito. Qué eventos forman cada patrón está en Nucleo/PatronHaptico (con pruebas);
// aquí solo se traducen a Core Haptics y se lleva el ritmo.

import CoreHaptics
import Foundation
import Nucleo

@MainActor
public final class GuiaHaptica {
    private var motor: CHHapticEngine?
    private var tarea: Task<Void, Never>?
    private var salida = SalidaHaptica.silencio
    private var ultimoPulso = Date.distantPast
    private var ultimoIntercalado = Date.distantPast
    /// Mientras suena una señal de hito no se dan pulsos repetidos.
    private var ocupadaHasta = Date.distantPast

    /// Se llama con cada pulso de guiado (no con los intercalados): ahí suena el tono (RF-17), para
    /// que vibración y sonido lleven exactamente el mismo ritmo.
    public var alPulsar: (() -> Void)?

    /// Intensidad elegida por el usuario (D18), de 0 a 1. Escala todos los pulsos sin llegar a
    /// apagarlos: la vibración es la salida principal (RF-04). Ver `PatronHaptico.escala`.
    public var intensidadUsuario: Double = 1

    public init() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        motor = try? CHHapticEngine()
        motor?.resetHandler = { [weak self] in
            Task { @MainActor in try? self?.motor?.start() }
        }
        try? motor?.start()
    }

    public func aplicar(_ salida: SalidaHaptica) {
        self.salida = salida
    }

    /// Señal única de un cambio de estado (localizado, encontrado, perdido).
    public func senalar(_ hito: SenalDeHito) {
        let eventos = PatronHaptico.eventos(hito: hito)
        ocupadaHasta = Date().addingTimeInterval(PatronHaptico.duracion(eventos) + 0.1)
        reproducir(eventos)
    }

    /// El ritmo se comprueba cada pocos milisegundos en vez de dormir el intervalo entero: así un
    /// cambio de lento a rápido (p. ej. de «desconocido» a guiado) se nota al instante.
    public func iniciar() {
        tarea?.cancel()
        tarea = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.avanzar(Date())
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    public func detener() {
        tarea?.cancel()
        tarea = nil
    }

    private func avanzar(_ ahora: Date) {
        guard let intervalo = salida.intervalo, ahora >= ocupadaHasta,
              ahora.timeIntervalSince(ultimoPulso) >= intervalo else { return }
        ultimoPulso = ahora
        if let intercalado = salida.intercalado,
           ahora.timeIntervalSince(ultimoIntercalado) >= PatronHaptico.cadenciaIntercalado {
            ultimoIntercalado = ahora
            reproducir(PatronHaptico.eventos(pulso: intercalado, intensidad: intercalado == .suave ? 0.4 : 0.8,
                                             intervalo: intervalo))
            return
        }
        reproducir(PatronHaptico.eventos(pulso: salida.patron, intensidad: salida.intensidad, intervalo: intervalo))
        if salida.patron == .toque { alPulsar?() }
    }

    private func reproducir(_ eventos: [EventoHaptico]) {
        guard let motor, !eventos.isEmpty else { return }
        let escala = PatronHaptico.escala(intensidadUsuario)
        let nativos = eventos.map { e in
            let parametros = [CHHapticEventParameter(parameterID: .hapticIntensity, value: e.intensidad * escala),
                              CHHapticEventParameter(parameterID: .hapticSharpness, value: e.nitidez)]
            return e.duracion > 0
                ? CHHapticEvent(eventType: .hapticContinuous, parameters: parametros, relativeTime: e.tiempo,
                                duration: e.duracion)
                : CHHapticEvent(eventType: .hapticTransient, parameters: parametros, relativeTime: e.tiempo)
        }
        guard let patron = try? CHHapticPattern(events: nativos, parameters: []),
              let reproductor = try? motor.makePlayer(with: patron) else { return }
        try? reproductor.start(atTime: CHHapticTimeImmediate)
    }
}
