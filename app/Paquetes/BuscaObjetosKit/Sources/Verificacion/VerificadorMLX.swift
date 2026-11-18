// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// VLM en el iPhone con MLX Swift (AD-10). Los pesos van dentro de la app (carpeta generada por
// modelos/vlm/preparar_vlm_app.py, sin versionar) y se cargan desde disco: nada se descarga ni sale
// del teléfono. El modelo se carga la primera vez que se pregunta y se queda en memoria hasta que el
// sistema avisa de falta de memoria o la app pasa a segundo plano.
//
// Cada pregunta es independiente (sesión nueva, sin historial) y con temperatura 0, como en la
// evaluación con datos públicos (modelos/vlm/evaluar_vlm.py), para que la respuesta sea repetible.

import CoreImage
import Darwin
import os
import Foundation
import MLX
import MLXLMCommon
import MLXVLM
import QuartzCore
import Tokenizers

public actor VerificadorMLX: VerificadorVisual {
    public nonisolated let nombreModelo: String
    private let carpeta: URL
    private var modelo: ModelContainer?

    /// Lado de la imagen que recibe el modelo. SmolVLM2 trabaja con bloques de 512 px; una imagen
    /// mayor se trocea en varios y multiplica el tiempo.
    public static let ladoImagen: CGFloat = 512
    /// Memoria que MLX puede retener en su caché entre preguntas. Se limita para no competir con
    /// ARKit y los modelos de Core ML, que siguen en marcha.
    public static let limiteCacheMB = 64

    /// - Parameter carpeta: carpeta con config.json, pesos .safetensors y tokenizador.
    public init(carpeta: URL, nombre: String? = nil) {
        self.carpeta = carpeta
        nombreModelo = nombre ?? carpeta.lastPathComponent
    }

    public func preguntar(_ pregunta: String, imagen: CIImage, maxTokens: Int) async throws -> RespuestaVisual {
        var msCarga = 0.0
        if modelo == nil {
            let t0 = CACurrentMediaTime()
            Memory.cacheLimit = Self.limiteCacheMB * 1024 * 1024
            modelo = try await loadModelContainer(from: carpeta, using: CargadorDeTokenizador())
            msCarga = (CACurrentMediaTime() - t0) * 1000
        }
        guard let modelo else { throw CancellationError() }
        var parametros = GenerateParameters()
        parametros.maxTokens = maxTokens
        parametros.temperature = 0
        let sesion = ChatSession(modelo, generateParameters: parametros,
                                 processing: .init(resize: CGSize(width: Self.ladoImagen, height: Self.ladoImagen)))
        let t1 = CACurrentMediaTime()
        let texto = try await sesion.respond(to: pregunta, image: .ciImage(imagen))
        let ms = (CACurrentMediaTime() - t1) * 1000
        return RespuestaVisual(texto: texto.trimmingCharacters(in: .whitespacesAndNewlines), milisegundos: ms,
                               msCarga: msCarga, mbProceso: Self.memoriaDelProcesoMB(),
                               mbPicoMLX: Double(Memory.peakMemory) / 1_048_576)
    }

    public func liberar() {
        modelo = nil
        Memory.clearCache()
    }

    /// Memoria física atribuida al proceso (la que usa iOS para decidir si cierra la app), en MB.
    public static func memoriaDelProcesoMB() -> Double {
        var info = task_vm_info_data_t()
        var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) }
        }
        return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    /// Lo que le queda a la app antes de que iOS la cierre por memoria, en MB (0 en el Mac).
    public static func memoriaDisponibleMB() -> Double {
        #if os(iOS)
        return Double(os_proc_available_memory()) / 1_048_576
        #else
        return 0
        #endif
    }
}

/// Adapta el tokenizador de swift-transformers al protocolo de MLXLMCommon (lo mismo que hace la
/// macro #huggingFaceTokenizerLoader, sin depender del cliente de descargas de Hugging Face).
struct CargadorDeTokenizador: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        PuenteDeTokenizador(try await AutoTokenizer.from(modelFolder: directory))
    }
}

struct PuenteDeTokenizador: MLXLMCommon.Tokenizer {
    private let base: any Tokenizers.Tokenizer

    init(_ base: any Tokenizers.Tokenizer) { self.base = base }

    func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        base.encode(text: text, addSpecialTokens: addSpecialTokens)
    }

    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        base.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens)
    }

    func convertTokenToId(_ token: String) -> Int? { base.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { base.convertIdToToken(id) }
    var bosToken: String? { base.bosToken }
    var eosToken: String? { base.eosToken }
    var unknownToken: String? { base.unknownToken }

    func applyChatTemplate(messages: [[String: any Sendable]], tools: [[String: any Sendable]]?,
                           additionalContext: [String: any Sendable]?) throws -> [Int] {
        do {
            return try base.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext)
        } catch Tokenizers.TokenizerError.missingChatTemplate {
            throw MLXLMCommon.TokenizerError.missingChatTemplate
        }
    }
}
