// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Tokenizador BPE de CLIP reimplementado en Swift (D05). Reproduce `clip.tokenize` (simple_tokenizer.py
// de OpenAI, MIT, en la versión que usa Ultralytics) para que el codificador MobileCLIP2-B reciba en el
// iPhone exactamente los mismos tokens que en el Mac. Pasos:
//   1. limpieza: lo que hace ftfy con texto corriente (NFC, comillas tipográficas, ligaduras, ancho
//      completo), entidades HTML dos veces, espacios colapsados y minúsculas;
//   2. troceado con la expresión regular de CLIP (contracciones, letras, dígitos sueltos, signos);
//   3. cada trozo pasa a bytes UTF-8 y cada byte a un carácter visible (bytes_to_unicode);
//   4. fusiones BPE por orden de prioridad (48 894 en clip_fusiones_bpe.txt); el último símbolo de la
//      palabra lleva "</w>";
//   5. [inicio] + tokens + [fin], recortado a 77 con el token de fin en la última posición.
// La equivalencia se comprueba con 222 casos generados por modelos/generar_tokenizador.py.

import Foundation

public final class TokenizadorCLIP: @unchecked Sendable {
    public enum Error: Swift.Error, Equatable {
        case fusionesNoEncontradas
        case fusionesIncorrectas(lineas: Int)
    }

    public static let longitudContexto = 77
    public static let numeroDeFusiones = 48_894
    public let tokenInicio: Int32
    public let tokenFin: Int32

    private let codificador: [String: Int32]
    private let rangos: [Par: Int]
    private let byteACaracter: [String]
    private let patron: NSRegularExpression
    private var cache: [String: [Int32]] = [:]
    private let cerrojo = NSLock()

    private struct Par: Hashable {
        let a: String
        let b: String
    }

    /// Carga las fusiones del paquete (Recursos/clip_fusiones_bpe.txt).
    public convenience init() throws {
        guard let url = Bundle.module.url(forResource: "clip_fusiones_bpe", withExtension: "txt") else {
            throw Error.fusionesNoEncontradas
        }
        try self.init(fusiones: String(contentsOf: url, encoding: .utf8))
    }

    /// - Parameter fusiones: una fusión por línea ("a b"), sin cabecera (hay fusiones que empiezan por «#»).
    public init(fusiones texto: String) throws {
        let lineas = texto.split(separator: "\n", omittingEmptySubsequences: true)
        guard lineas.count == Self.numeroDeFusiones else { throw Error.fusionesIncorrectas(lineas: lineas.count) }

        let bytes = Self.bytesAUnicode()
        byteACaracter = bytes
        // Vocabulario en el mismo orden que SimpleTokenizer: caracteres de bytes en el orden del
        // diccionario de Python (primero los visibles, después el resto; no por valor de byte), los
        // mismos con </w>, fusiones y especiales.
        let ordenPython = Self.bytesVisibles.map { bytes[$0] }
            + (0..<256).filter { !Self.bytesVisibles.contains($0) }.map { bytes[$0] }
        var vocabulario = ordenPython + ordenPython.map { $0 + "</w>" }
        var rangos: [Par: Int] = [:]
        rangos.reserveCapacity(lineas.count)
        for (i, linea) in lineas.enumerated() {
            let partes = linea.split(separator: " ", maxSplits: 1)
            guard partes.count == 2 else { throw Error.fusionesIncorrectas(lineas: lineas.count) }
            let a = String(partes[0]), b = String(partes[1])
            rangos[Par(a: a, b: b)] = i
            vocabulario.append(a + b)
        }
        vocabulario += ["<|startoftext|>", "<|endoftext|>"]
        var codificador: [String: Int32] = [:]
        codificador.reserveCapacity(vocabulario.count)
        for (i, simbolo) in vocabulario.enumerated() { codificador[simbolo] = Int32(i) }
        self.codificador = codificador
        self.rangos = rangos
        tokenInicio = codificador["<|startoftext|>"]!
        tokenFin = codificador["<|endoftext|>"]!
        patron = try NSRegularExpression(
            pattern: #"<\|startoftext\|>|<\|endoftext\|>|'s|'t|'re|'ve|'m|'ll|'d|[\p{L}]+|[\p{N}]|[^\s\p{L}\p{N}]+"#,
            options: [.caseInsensitive])
    }

    /// Tokens con inicio y fin, sin relleno (como mucho 77).
    public func tokens(_ texto: String) -> [Int32] {
        var resultado = [tokenInicio] + codificar(texto) + [tokenFin]
        if resultado.count > Self.longitudContexto {
            resultado = Array(resultado.prefix(Self.longitudContexto))
            resultado[Self.longitudContexto - 1] = tokenFin
        }
        return resultado
    }

    /// Fila de 77 tokens con relleno de ceros: la entrada «tokens» del codificador.
    public func filaDeEntrada(_ texto: String) -> [Int32] {
        let t = tokens(texto)
        return t + Array(repeating: 0, count: Self.longitudContexto - t.count)
    }

    /// Tokens del texto sin inicio ni fin.
    public func codificar(_ texto: String) -> [Int32] {
        let limpio = Self.limpiar(texto)
        let ns = limpio as NSString
        var salida: [Int32] = []
        for coincidencia in patron.matches(in: limpio, range: NSRange(location: 0, length: ns.length)) {
            let trozo = ns.substring(with: coincidencia.range)
            let simbolos = trozo.utf8.map { byteACaracter[Int($0)] }.joined()
            salida += bpe(simbolos)
        }
        return salida
    }

    // MARK: - BPE

    private func bpe(_ palabra: String) -> [Int32] {
        cerrojo.lock()
        if let guardado = cache[palabra] { cerrojo.unlock(); return guardado }
        cerrojo.unlock()

        // Símbolos iniciales: un escalar Unicode cada uno (los caracteres de bytes_to_unicode no se
        // combinan entre sí, pero se trabaja con escalares para no depender de los grafemas).
        var simbolos = palabra.unicodeScalars.map { String($0) }
        simbolos[simbolos.count - 1] += "</w>"
        while simbolos.count > 1 {
            var mejor: (rango: Int, indice: Int)?
            for i in 0..<(simbolos.count - 1) {
                if let r = rangos[Par(a: simbolos[i], b: simbolos[i + 1])], r < (mejor?.rango ?? .max) {
                    mejor = (r, i)
                }
            }
            guard let mejor else { break }
            // Se fusionan todas las apariciones del par, de izquierda a derecha (como en Python).
            let a = simbolos[mejor.indice], b = simbolos[mejor.indice + 1]
            var nuevos: [String] = []
            nuevos.reserveCapacity(simbolos.count)
            var i = 0
            while i < simbolos.count {
                if i < simbolos.count - 1 && simbolos[i] == a && simbolos[i + 1] == b {
                    nuevos.append(a + b)
                    i += 2
                } else {
                    nuevos.append(simbolos[i])
                    i += 1
                }
            }
            simbolos = nuevos
        }
        let ids = simbolos.compactMap { codificador[$0] }

        cerrojo.lock()
        cache[palabra] = ids
        cerrojo.unlock()
        return ids
    }

    // MARK: - Limpieza

    /// Equivalente a whitespace_clean(basic_clean(texto)).lower() para texto corriente. De ftfy se
    /// reproducen las correcciones que pueden aparecer en una consulta (no la reparación de mojibake).
    static func limpiar(_ texto: String) -> String {
        var t = texto.precomposedStringWithCanonicalMapping  // NFC
        var escalares = String.UnicodeScalarView()
        for e in t.unicodeScalars {
            switch e.value {
            case 0x2018, 0x2019, 0x201A, 0x201B: escalares.append("'")       // comillas simples tipográficas
            case 0x201C, 0x201D, 0x201E, 0x201F: escalares.append("\"")      // comillas dobles tipográficas
            case 0xFB00...0xFB06:                                              // ligaduras latinas (ﬁ → fi)
                escalares.append(contentsOf: String(e).decomposedStringWithCompatibilityMapping.unicodeScalars)
            case 0xFF01...0xFF5E: escalares.append(Unicode.Scalar(e.value - 0xFEE0)!)  // ancho completo
            case 0x3000: escalares.append(" ")
            default: escalares.append(e)
            }
        }
        t = String(escalares)
        t = desescaparHTML(desescaparHTML(t))
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        t = t.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return t.lowercased()
    }

    private static let entidades: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
    ]

    /// Entidades HTML con nombre más comunes y numéricas (&#39; &#x27;).
    static func desescaparHTML(_ texto: String) -> String {
        guard texto.contains("&") else { return texto }
        let regex = try! NSRegularExpression(pattern: "&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z]+);")
        let ns = texto as NSString
        var resultado = ""
        var ultimo = 0
        for m in regex.matches(in: texto, range: NSRange(location: 0, length: ns.length)) {
            resultado += ns.substring(with: NSRange(location: ultimo, length: m.range.location - ultimo))
            let cuerpo = ns.substring(with: m.range(at: 1))
            var sustituto: String?
            if cuerpo.hasPrefix("#x") || cuerpo.hasPrefix("#X") {
                sustituto = UInt32(cuerpo.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String($0) }
            } else if cuerpo.hasPrefix("#") {
                sustituto = UInt32(cuerpo.dropFirst()).flatMap(Unicode.Scalar.init).map { String($0) }
            } else {
                sustituto = entidades[cuerpo]
            }
            resultado += sustituto ?? ns.substring(with: m.range)
            ultimo = m.range.location + m.range.length
        }
        return resultado + ns.substring(from: ultimo)
    }

    /// bytes_to_unicode de CLIP: cada byte (0–255) → un carácter visible, sin espacios ni controles.
    static let bytesVisibles = Array(33...126) + Array(161...172) + Array(174...255)

    static func bytesAUnicode() -> [String] {
        let visibles = bytesVisibles
        var tabla = [String](repeating: "", count: 256)
        for b in visibles { tabla[b] = String(Unicode.Scalar(UInt32(b))!) }
        var n: UInt32 = 0
        for b in 0..<256 where !visibles.contains(b) {
            tabla[b] = String(Unicode.Scalar(256 + n)!)
            n += 1
        }
        return tabla
    }
}
