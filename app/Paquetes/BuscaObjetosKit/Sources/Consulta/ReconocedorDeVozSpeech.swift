// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Voz → texto en español con el framework Speech, siempre en el dispositivo (RF-01, RNF-01; D07).
// `requiresOnDeviceRecognition = true` impide que el audio salga del teléfono: si el modelo de
// español no está descargado, se informa al usuario en vez de usar el servidor de Apple.
//
// El reconocedor en el dispositivo no da resultado final hasta que se cierra el audio, así que el
// final de la frase se decide aquí: silencio tras la última palabra (`pausaFinal`), nada oído en
// `esperaInicial` o tope de `duracionMaxima`. Los nombres del diccionario se pasan como
// `contextualStrings` para que el reconocedor prefiera «sartén» o «monedero» a palabras parecidas.

import AVFoundation
import Foundation
import Speech

@MainActor
public final class ReconocedorDeVozSpeech: ReconocedorDeVoz {
    public enum Error: Swift.Error, Equatable, LocalizedError {
        case sinPermisoDeVoz
        case sinPermisoDeMicrofono
        case noDisponibleEnElDispositivo
        case noSeHaOidoNada
        case yaEscuchando
        case audio(String)

        public var errorDescription: String? {
            switch self {
            case .sinPermisoDeVoz: return "Falta el permiso de reconocimiento de voz. Actívalo en Ajustes."
            case .sinPermisoDeMicrofono: return "Falta el permiso del micrófono. Actívalo en Ajustes."
            case .noDisponibleEnElDispositivo:
                return "El reconocimiento de voz en español sin conexión no está disponible. Activa el dictado en español en Ajustes, General, Teclado."
            case .noSeHaOidoNada: return "No te he oído."
            case .yaEscuchando: return "Ya estoy escuchando."
            case .audio(let detalle): return "No se ha podido usar el micrófono (\(detalle))."
            }
        }
    }

    public var pausaFinal: TimeInterval = 1.2
    public var esperaInicial: TimeInterval = 6
    public var duracionMaxima: TimeInterval = 10

    private let reconocedor: SFSpeechRecognizer?
    /// Se puede cambiar entre escuchas (los alias del vocabulario personal se añaden aquí, D13).
    public var contexto: [String]
    private let motor = AVAudioEngine()
    private var peticion: SFSpeechAudioBufferRecognitionRequest?
    private var tarea: SFSpeechRecognitionTask?
    private var continuacion: CheckedContinuation<String, Swift.Error>?
    private var ultimoTexto = ""
    private var ultimoCambio = Date()
    private var inicio = Date()
    private var vigilancia: Task<Void, Never>?

    /// - Parameter contexto: nombres que el reconocedor debe favorecer (los del diccionario).
    public init(idioma: String = "es-ES", contexto: [String] = []) {
        reconocedor = SFSpeechRecognizer(locale: Locale(identifier: idioma))
        self.contexto = contexto
    }

    /// Pide los dos permisos (voz y micrófono) la primera vez.
    public static func pedirPermisos() async throws {
        let voz = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
        }
        guard voz == .authorized else { throw Error.sinPermisoDeVoz }
        guard await AVAudioApplication.requestRecordPermission() else { throw Error.sinPermisoDeMicrofono }
    }

    public func escuchar(alOirParcial: @escaping @MainActor (String) -> Void) async throws -> String {
        guard continuacion == nil else { throw Error.yaEscuchando }
        try await Self.pedirPermisos()
        guard let reconocedor, reconocedor.isAvailable, reconocedor.supportsOnDeviceRecognition else {
            throw Error.noDisponibleEnElDispositivo
        }

        let peticion = SFSpeechAudioBufferRecognitionRequest()
        peticion.requiresOnDeviceRecognition = true  // el audio nunca sale del teléfono (RNF-01)
        peticion.shouldReportPartialResults = true
        peticion.taskHint = .search
        peticion.contextualStrings = contexto
        self.peticion = peticion

        do {
            try Self.prepararSesionDeAudio()
            let entrada = motor.inputNode
            entrada.removeTap(onBus: 0)
            entrada.installTap(onBus: 0, bufferSize: 1024, format: entrada.outputFormat(forBus: 0),
                               block: Self.alimentar(peticion))
            motor.prepare()
            try motor.start()
        } catch {
            limpiar()
            throw Error.audio(error.localizedDescription)
        }

        ultimoTexto = ""
        inicio = Date()
        ultimoCambio = inicio
        return try await withCheckedThrowingContinuation { c in
            continuacion = c
            tarea = reconocedor.recognitionTask(with: peticion, resultHandler: Self.manejador { [weak self] texto, final, error in
                self?.alRecibir(texto: texto, final: final, error: error, alOirParcial: alOirParcial)
            })
            vigilancia = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(100))
                    self?.comprobarFinDeFrase()
                }
            }
        }
    }

    public func cancelar() {
        terminar(con: .failure(CancellationError()))
    }

    // MARK: - Fin de la frase

    private func alRecibir(texto: String?, final: Bool, error: Swift.Error?,
                           alOirParcial: @MainActor (String) -> Void) {
        if let texto, !texto.isEmpty {
            if texto != ultimoTexto { ultimoTexto = texto; ultimoCambio = Date() }
            alOirParcial(texto)
        }
        if final {
            terminar(con: ultimoTexto.isEmpty ? .failure(Error.noSeHaOidoNada) : .success(ultimoTexto))
        } else if error != nil {
            // Al cerrar el audio sin voz, Speech informa un error: con texto parcial se da por bueno.
            terminar(con: ultimoTexto.isEmpty ? .failure(Error.noSeHaOidoNada) : .success(ultimoTexto))
        }
    }

    private func comprobarFinDeFrase() {
        let ahora = Date()
        if ultimoTexto.isEmpty {
            if ahora.timeIntervalSince(inicio) > esperaInicial { terminar(con: .failure(Error.noSeHaOidoNada)) }
        } else if ahora.timeIntervalSince(ultimoCambio) > pausaFinal || ahora.timeIntervalSince(inicio) > duracionMaxima {
            terminar(con: .success(ultimoTexto))
        }
    }

    private func terminar(con resultado: Result<String, Swift.Error>) {
        guard let c = continuacion else { return }
        continuacion = nil
        limpiar()
        c.resume(with: resultado)
    }

    private func limpiar() {
        vigilancia?.cancel()
        vigilancia = nil
        if motor.isRunning { motor.stop() }
        motor.inputNode.removeTap(onBus: 0)
        peticion?.endAudio()
        tarea?.cancel()
        tarea = nil
        peticion = nil
    }

    // MARK: - Audio

    /// Grabación y reproducción a la vez: la voz de la app sigue sonando por el altavoz (también con
    /// el interruptor de silencio) y la vibración no se silencia mientras el micrófono está abierto.
    static func prepararSesionDeAudio() throws {
        let sesion = AVAudioSession.sharedInstance()
        try sesion.setCategory(.playAndRecord, mode: .default,
                               options: [.defaultToSpeaker, .duckOthers, .allowBluetoothHFP])
        try sesion.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try sesion.setActive(true, options: .notifyOthersOnDeactivation)
    }

    /// Los bloques se crean fuera del actor principal porque Speech y AVAudioEngine los llaman desde
    /// sus propios hilos; el resultado se pasa al actor principal.
    nonisolated private static func alimentar(_ peticion: SFSpeechAudioBufferRecognitionRequest)
        -> AVAudioNodeTapBlock {
        { buffer, _ in peticion.append(buffer) }
    }

    nonisolated private static func manejador(
        _ alRecibir: @escaping @MainActor (String?, Bool, Swift.Error?) -> Void
    ) -> (SFSpeechRecognitionResult?, Swift.Error?) -> Void {
        { resultado, error in
            let texto = resultado?.bestTranscription.formattedString
            let final = resultado?.isFinal ?? false
            Task { @MainActor in alRecibir(texto, final, error) }
        }
    }
}
