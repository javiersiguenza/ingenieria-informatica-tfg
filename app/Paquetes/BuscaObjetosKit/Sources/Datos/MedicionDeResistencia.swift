// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Medición de resistencia (V01): una búsqueda sostenida durante varios minutos, partida en tramos
// de un minuto. De cada tramo se guarda lo que ya mide la búsqueda (fotogramas por segundo y
// latencias por etapa) junto con el estado térmico, la batería y la memoria del proceso, para
// comprobar RNF-03 y RNF-06 (30 minutos de uso sin degradación). El informe se queda en el
// teléfono, en un fichero aparte de las métricas: no se envía a la plataforma.

import Foundation

/// Lo medido al terminar un tramo de la búsqueda sostenida.
public struct MuestraDeResistencia: Codable, Equatable, Sendable {
    /// Segundos desde el inicio de la medición.
    public var segundo: Int
    /// nominal, fair, serious o critical (`ProcessInfo.thermalState`).
    public var estadoTermico: String
    /// Nivel de batería de 0 a 1; nil si el sistema no lo da (simulador).
    public var bateria: Double?
    public var enchufado: Bool
    public var memoriaMB: Double
    public var fps: Double?
    /// Del fotograma a la señal, en el tramo.
    public var totalP50Ms: Double?
    public var totalP95Ms: Double?
    public var detectorP50Ms: Double?
    public var fotogramas: Int?

    enum CodingKeys: String, CodingKey {
        case segundo, bateria, enchufado, fps, fotogramas
        case estadoTermico = "estado_termico"
        case memoriaMB = "memoria_mb"
        case totalP50Ms = "total_p50_ms"
        case totalP95Ms = "total_p95_ms"
        case detectorP50Ms = "detector_p50_ms"
    }

    /// Muestra de un tramo a partir de la búsqueda que lo ha medido.
    public init(segundo: Int, estadoTermico: String, bateria: Double?, enchufado: Bool, memoriaMB: Double,
                tramo: SesionDeMetricas?) {
        self.segundo = segundo
        self.estadoTermico = estadoTermico
        self.bateria = bateria
        self.enchufado = enchufado
        self.memoriaMB = memoriaMB
        fps = tramo?.fpsMedio
        let total = tramo?.latencia(.total)?.datos
        totalP50Ms = total?["p50_ms"]?.numero
        totalP95Ms = total?["p95_ms"]?.numero
        fotogramas = total?["n"]?.numero.map { Int($0) }
        detectorP50Ms = tramo?.latencia(.detector)?.datos["p50_ms"]?.numero
    }
}

public struct InformeDeResistencia: Codable, Equatable, Sendable {
    public static let formatoActual = 1
    /// Orden de gravedad de los estados térmicos del sistema.
    public static let estadosTermicos = ["nominal", "fair", "serious", "critical"]

    public var formato: Int
    public var inicio: Date
    public var dispositivo: String
    public var sistema: String
    public var versionApp: String
    public var objeto: String
    public var segundosPorTramo: Int
    /// La comprobación con el modelo de visión al localizar estaba activada durante la medición;
    /// nil en los informes anteriores a este campo (entonces lo estaba siempre).
    public var comprobacionAutomatica: Bool?
    public var muestras: [MuestraDeResistencia]

    public init(inicio: Date, dispositivo: String, sistema: String, versionApp: String, objeto: String,
                segundosPorTramo: Int, comprobacionAutomatica: Bool? = nil, muestras: [MuestraDeResistencia] = []) {
        formato = Self.formatoActual
        self.inicio = inicio
        self.dispositivo = dispositivo
        self.sistema = sistema
        self.versionApp = versionApp
        self.objeto = objeto
        self.segundosPorTramo = segundosPorTramo
        self.comprobacionAutomatica = comprobacionAutomatica
        self.muestras = muestras
    }

    enum CodingKeys: String, CodingKey {
        case formato, inicio, dispositivo, sistema, objeto, muestras
        case versionApp = "version_app"
        case segundosPorTramo = "segundos_por_tramo"
        case comprobacionAutomatica = "comprobacion_automatica"
    }

    /// El estado térmico más grave de toda la medición.
    public var peorEstadoTermico: String? {
        muestras.map(\.estadoTermico).max { Self.gravedad($0) < Self.gravedad($1) }
    }

    static func gravedad(_ estado: String) -> Int { estadosTermicos.firstIndex(of: estado) ?? -1 }

    /// Puntos de batería (de 0 a 100) gastados por hora, entre la primera muestra y la última. nil
    /// si el dispositivo estuvo enchufado en algún momento o no hay dos lecturas separadas.
    public var bateriaPorHora: Double? {
        guard !muestras.contains(where: \.enchufado),
              let primera = muestras.first, let ultima = muestras.last,
              let a = primera.bateria, let b = ultima.bateria, ultima.segundo > primera.segundo else { return nil }
        return (a - b) * 100 * 3600 / Double(ultima.segundo - primera.segundo)
    }

    /// Cociente entre los fotogramas por segundo del último tercio y los del primero (1 = sin
    /// degradación). nil con menos de tres tramos medidos.
    public var fpsFinalFrenteAInicial: Double? {
        let valores = muestras.compactMap(\.fps)
        guard valores.count >= 3 else { return nil }
        let n = max(1, valores.count / 3)
        let inicial = valores.prefix(n).reduce(0, +) / Double(n)
        let final = valores.suffix(n).reduce(0, +) / Double(n)
        return inicial > 0 ? final / inicial : nil
    }

    public func codificar() throws -> Data {
        let codificador = JSONEncoder()
        codificador.dateEncodingStrategy = .iso8601
        codificador.outputFormatting = [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted]
        return try codificador.encode(self)
    }

    public static func decodificar(_ datos: Data) throws -> InformeDeResistencia {
        let decodificador = JSONDecoder()
        decodificador.dateDecodingStrategy = .iso8601
        return try decodificador.decode(InformeDeResistencia.self, from: datos)
    }

    /// «resistencia_2026-12-07_1130.json», con la hora local del teléfono.
    public static func nombreDeFichero(fecha: Date, zona: TimeZone = .current) -> String {
        let formato = DateFormatter()
        formato.locale = Locale(identifier: "en_US_POSIX")
        formato.timeZone = zona
        formato.dateFormat = "yyyy-MM-dd_HHmm"
        return "resistencia_\(formato.string(from: fecha)).json"
    }

    /// Escribe el informe en `carpeta` (se sobrescribe tras cada tramo: si la app se cierra a
    /// mitad, queda lo medido hasta entonces).
    @discardableResult
    public func escribir(en carpeta: URL) throws -> URL {
        try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true)
        let url = carpeta.appendingPathComponent(Self.nombreDeFichero(fecha: inicio))
        try codificar().write(to: url, options: .atomic)
        return url
    }
}
