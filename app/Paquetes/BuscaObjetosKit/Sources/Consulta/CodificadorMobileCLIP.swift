// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Texto en inglés → vector de consulta del detector (AD-04, D05). Primero el diccionario (vector
// precalculado, umbral y tamaño del objeto); si el objeto no está, el respaldo: tokenizador CLIP en
// Swift + MobileCLIP2-B con RepRTA en Core ML (pal8, 65 MB), que da el mismo vector que
// `get_text_pe` de Ultralytics (coseno ≥ 0,9996 en 195 frases, modelos/exportar_codificador.py).
// Se ejecuta en CPU + GPU: el Neural Engine del A16 da vectores erróneos con este modelo (ver init).

import CoreML
import Foundation
import Nucleo

/// Lo mínimo que necesita el respaldo: texto → vector normalizado de 512 (permite probar sin modelo).
public protocol ModeloDeTexto: Sendable {
    func vector(para texto: String) throws -> [Float]
}

/// MobileCLIP2-B + RepRTA en Core ML: entrada «tokens» [1, 77] Int32, salida «vector» [1, 512].
public final class CodificadorMobileCLIP: ModeloDeTexto, @unchecked Sendable {
    public enum Error: Swift.Error, Equatable {
        case salidaIncorrecta
    }

    private let modelo: MLModel
    private let tokenizador: TokenizadorCLIP
    private let cerrojo = NSLock()  // MLModel admite llamadas concurrentes, pero una consulta es rara: se serializa

    /// - Parameter url: modelo compilado (.mlmodelc) dentro del paquete de la app.
    /// - Parameter unidades: CPU + GPU por defecto. Medido el 2026-11-11 en el iPhone 14 Pro Max: con
    ///   el Neural Engine del A16 el vector sale mal (coseno 0,12–0,15 con el de PyTorch), mientras que
    ///   CPU y GPU dan 0,9998 (en el Mac M5 las tres unidades dan 0,9998). Al ejecutarse una vez por
    ///   consulta no hace falta el Neural Engine, y así se evitan también los 20–35 s que tarda en
    ///   compilar el modelo para él en el primer arranque.
    public init(url: URL, tokenizador: TokenizadorCLIP, unidades: MLComputeUnits = .cpuAndGPU) throws {
        let configuracion = MLModelConfiguration()
        configuracion.computeUnits = unidades
        modelo = try MLModel(contentsOf: url, configuration: configuracion)
        self.tokenizador = tokenizador
    }

    public func vector(para texto: String) throws -> [Float] {
        let fila = tokenizador.filaDeEntrada(texto)
        let entrada = try MLMultiArray(shape: [1, NSNumber(value: TokenizadorCLIP.longitudContexto)], dataType: .int32)
        let puntero = entrada.dataPointer.bindMemory(to: Int32.self, capacity: fila.count)
        for (i, t) in fila.enumerated() { puntero[i] = t }

        cerrojo.lock()
        defer { cerrojo.unlock() }
        let salida = try modelo.prediction(from: MLDictionaryFeatureProvider(dictionary: ["tokens": entrada]))
        guard let v = salida.featureValue(for: "vector")?.multiArrayValue,
              v.count == DiccionarioDeConsultas.dimensionVector else { throw Error.salidaIncorrecta }
        return VectorDeTexto.normalizado((0..<v.count).map { v[$0].floatValue })
    }
}

public enum VectorDeTexto {
    /// Normalización L2 (el modelo ya normaliza; se repite para absorber el redondeo de FP16).
    public static func normalizado(_ v: [Float]) -> [Float] {
        let norma = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return norma > 0 ? v.map { $0 / norma } : v
    }

    public static func coseno(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var ab: Float = 0, aa: Float = 0, bb: Float = 0
        for i in a.indices { ab += a[i] * b[i]; aa += a[i] * a[i]; bb += b[i] * b[i] }
        return aa > 0 && bb > 0 ? ab / (aa.squareRoot() * bb.squareRoot()) : 0
    }
}

/// Diccionario primero y codificador de respaldo después (contrato `CodificadorDeTexto`).
public struct CodificadorConDiccionario: CodificadorDeTexto, Sendable {
    public enum Error: Swift.Error, Equatable {
        case textoVacio
        case sinRespaldo(String)
    }

    /// Umbral de los objetos que no están en el diccionario (D04): percentil 75 de los umbrales
    /// calibrados con COCO/LVIS (2 % de alarmas falsas). Debe coincidir con modelos/diccionario/umbrales.csv.
    public static let umbralPorDefecto: Float = 0.245

    public let diccionario: DiccionarioDeConsultas?
    public let respaldo: ModeloDeTexto?

    public init(diccionario: DiccionarioDeConsultas?, respaldo: ModeloDeTexto?) {
        self.diccionario = diccionario
        self.respaldo = respaldo
    }

    public func consulta(para textoIngles: String, nombre: String) async throws -> ConsultaDeObjeto {
        let texto = textoIngles.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !texto.isEmpty else { throw Error.textoVacio }
        if let e = diccionario?.entrada(ingles: texto) {
            return ConsultaDeObjeto(nombre: nombre, textoIngles: e.en, vector: e.vector, umbral: e.umbral,
                                    rangoTamano: e.tamano.map { $0[0]...$0[1] }, origen: .diccionario)
        }
        guard let respaldo else { throw Error.sinRespaldo(texto) }
        // Sin rango de tamaño: para un objeto desconocido no se sabe; el filtro LiDAR no descarta nada.
        return ConsultaDeObjeto(nombre: nombre, textoIngles: texto, vector: try respaldo.vector(para: texto),
                                umbral: Self.umbralPorDefecto, rangoTamano: nil)
    }
}
