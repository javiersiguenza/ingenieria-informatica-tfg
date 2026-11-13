// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Lo que se guarda de cada búsqueda (RF-10, D12). Es exactamente el JSON que admite la plataforma
// en POST /v1/metricas/lotes (servidor/README.md, «API de métricas»): el mismo texto se guarda en
// el teléfono y, si el usuario lo activa, se envía. No hay ningún campo donde quepa una imagen,
// audio, una transcripción o una ubicación (RNF-12): solo números, códigos cortos y, si el objeto
// es del diccionario, su nombre en inglés.

import Foundation
import Nucleo

public enum ResultadoBusqueda: String, Codable, Sendable {
    /// El usuario confirma que tiene el objeto (D15).
    case encontrado
    /// Se cancela o se sustituye por otra búsqueda.
    case cancelado
    /// Se agota el tiempo sin encontrarlo.
    case tiempo
}

public enum TipoDeEvento: String, Codable, Sendable {
    case latencia, aviso, deteccion, verificacion
}

/// Valor de un dato de un evento: número, booleano o código corto. No admite texto libre.
public enum ValorDeDato: Codable, Equatable, Sendable {
    case entero(Int)
    case numero(Double)
    case logico(Bool)
    case codigo(String)

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        // El orden importa: un booleano no debe leerse como número, ni un entero como decimal.
        if let v = try? c.decode(Bool.self) { self = .logico(v) }
        else if let v = try? c.decode(Int.self) { self = .entero(v) }
        else if let v = try? c.decode(Double.self) { self = .numero(v) }
        else { self = .codigo(try c.decode(String.self)) }
    }

    /// Valor numérico, sea entero o decimal.
    public var numero: Double? {
        switch self {
        case .entero(let v): return Double(v)
        case .numero(let v): return v
        case .logico, .codigo: return nil
        }
    }

    /// En JSON 50 y 50.0 son el mismo número: un decimal sin parte fraccionaria se lee como entero
    /// y debe seguir siendo igual al que se escribió.
    public static func == (a: ValorDeDato, b: ValorDeDato) -> Bool {
        switch (a, b) {
        case (.logico(let x), .logico(let y)): return x == y
        case (.codigo(let x), .codigo(let y)): return x == y
        default:
            guard let x = a.numero, let y = b.numero else { return false }
            return x == y
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .entero(let v): try c.encode(v)
        case .numero(let v): try c.encode(v)
        case .logico(let v): try c.encode(v)
        case .codigo(let v): try c.encode(v)
        }
    }
}

public struct EventoDeMetricas: Codable, Equatable, Sendable {
    public var tipo: TipoDeEvento
    /// Milisegundos desde el inicio de la búsqueda.
    public var tMs: Int
    public var datos: [String: ValorDeDato]

    public init(tipo: TipoDeEvento, tMs: Int, datos: [String: ValorDeDato]) {
        self.tipo = tipo
        self.tMs = tMs
        self.datos = datos
    }

    enum CodingKeys: String, CodingKey {
        case tipo, datos
        case tMs = "t_ms"
    }
}

public struct SesionDeMetricas: Codable, Equatable, Sendable, Identifiable {
    /// Lo genera la app: reenviar una búsqueda no la duplica en el servidor.
    public var id: UUID
    public var inicio: Date
    /// Escenario de las pruebas de evaluación (V05); nil fuera de ellas.
    public var escenarioID: Int?
    /// Solo si el objeto es del diccionario; lo que el usuario describe con sus palabras no se guarda.
    public var objetoEn: String?
    public var origenVector: OrigenDeVector
    public var resultado: ResultadoBusqueda
    public var duracionMs: Int
    /// Fotogramas analizados por el detector por segundo de búsqueda.
    public var fpsMedio: Double?
    public var eventos: [EventoDeMetricas]

    enum CodingKeys: String, CodingKey {
        case id, inicio, resultado, eventos
        case escenarioID = "escenario_id"
        case objetoEn = "objeto_en"
        case origenVector = "origen_vector"
        case duracionMs = "duracion_ms"
        case fpsMedio = "fps_medio"
    }

    /// Eventos de un tipo, para leer la búsqueda en la propia app y en las pruebas.
    public func eventos(_ tipo: TipoDeEvento) -> [EventoDeMetricas] { eventos.filter { $0.tipo == tipo } }

    /// Resumen de latencia de una etapa («total» = del fotograma a la señal).
    public func latencia(_ etapa: EtapaDeLatencia) -> EventoDeMetricas? {
        eventos(.latencia).first { $0.datos["etapa"] == .codigo(etapa.rawValue) }
    }
}

/// JSON de las métricas: fechas ISO 8601 con zona (el servidor rechaza las horas sin zona) y claves
/// ordenadas para que la misma búsqueda produzca siempre los mismos bytes.
public enum CodificacionDeMetricas {
    public static func codificar(_ sesion: SesionDeMetricas) throws -> Data {
        let codificador = JSONEncoder()
        codificador.dateEncodingStrategy = .iso8601
        codificador.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try codificador.encode(sesion)
    }

    public static func decodificar(_ datos: Data) throws -> SesionDeMetricas {
        let decodificador = JSONDecoder()
        decodificador.dateDecodingStrategy = .iso8601
        return try decodificador.decode(SesionDeMetricas.self, from: datos)
    }

    /// Cuerpo de POST /v1/metricas/lotes a partir de búsquedas ya codificadas.
    public static func lote(_ sesiones: [Data]) -> Data {
        var cuerpo = Data(#"{"sesiones":["#.utf8)
        for (i, sesion) in sesiones.enumerated() {
            if i > 0 { cuerpo.append(UInt8(ascii: ",")) }
            cuerpo.append(sesion)
        }
        cuerpo.append(contentsOf: "]}".utf8)
        return cuerpo
    }
}

/// Códigos que admite el servidor en los datos de un evento (`^[a-z0-9_]{1,32}$`) y en el nombre del
/// objeto (`^[a-z0-9 -]{1,40}$`). Todo lo que no encaja se descarta en el teléfono.
public enum Codigo {
    /// «Mesa de centro» → "mesa_de_centro"; nil si no queda nada.
    public static func normalizar(_ texto: String) -> String? {
        let plano = texto.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es_ES"))
            .lowercased()
        var codigo = ""
        for c in plano.unicodeScalars {
            let valido = (c.value >= 97 && c.value <= 122) || (c.value >= 48 && c.value <= 57)
            if valido { codigo.unicodeScalars.append(c) } else if !codigo.hasSuffix("_"), !codigo.isEmpty { codigo.append("_") }
        }
        while codigo.hasSuffix("_") { codigo.removeLast() }
        codigo = String(codigo.prefix(32))
        return codigo.isEmpty ? nil : codigo
    }

    /// Nombre en inglés de un objeto del diccionario. Si la entrada tiene varias formulaciones
    /// ("mug|cup") se toma la primera, que es única en el diccionario.
    public static func objeto(_ ingles: String) -> String? {
        let primera = ingles.split(separator: "|").first.map(String.init) ?? ""
        let nombre = primera.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard (1...40).contains(nombre.unicodeScalars.count), nombre.unicodeScalars.allSatisfy({ c in
            (c.value >= 97 && c.value <= 122) || (c.value >= 48 && c.value <= 57) || c == " " || c == "-"
        }) else { return nil }
        return nombre
    }
}
