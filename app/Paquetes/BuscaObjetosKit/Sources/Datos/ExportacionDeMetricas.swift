// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Exportación de las búsquedas guardadas en el teléfono (D17) a un fichero JSON, para analizar la
// evaluación (V01, V05) aunque la plataforma no esté disponible o el envío esté desactivado. Cada
// búsqueda va con el mismo JSON que se envía al servidor (`CodificacionDeMetricas`), así que el
// mismo análisis sirve para lo exportado y para lo leído de la base de datos. Contiene lo mismo que
// el almacén local: nada de imágenes, audio ni lo que el usuario dijo (RNF-12).

import Foundation

public struct ExportacionDeMetricas: Codable, Equatable, Sendable {
    /// Versión del formato del fichero; cambia si cambia su estructura.
    public static let formatoActual = 1

    public var formato: Int
    public var exportado: Date
    public var versionApp: String
    public var sesiones: [SesionDeMetricas]

    public init(sesiones: [SesionDeMetricas], exportado: Date, versionApp: String) {
        formato = Self.formatoActual
        self.exportado = exportado
        self.versionApp = versionApp
        self.sesiones = sesiones
    }

    enum CodingKeys: String, CodingKey {
        case formato, exportado, sesiones
        case versionApp = "version_app"
    }

    /// JSON con fechas ISO 8601 con zona y claves ordenadas, como el de los lotes.
    public func codificar() throws -> Data {
        let codificador = JSONEncoder()
        codificador.dateEncodingStrategy = .iso8601
        codificador.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try codificador.encode(self)
    }

    public static func decodificar(_ datos: Data) throws -> ExportacionDeMetricas {
        let decodificador = JSONDecoder()
        decodificador.dateDecodingStrategy = .iso8601
        return try decodificador.decode(ExportacionDeMetricas.self, from: datos)
    }

    /// «metricas-20261129-1830.json», con la hora local del teléfono.
    public static func nombreDeFichero(fecha: Date, zona: TimeZone = .current) -> String {
        let formato = DateFormatter()
        formato.locale = Locale(identifier: "en_US_POSIX")
        formato.timeZone = zona
        formato.dateFormat = "yyyyMMdd-HHmm"
        return "metricas-\(formato.string(from: fecha)).json"
    }

    /// Escribe el fichero en una carpeta temporal propia (protegido mientras el teléfono está
    /// bloqueado) y devuelve su dirección para compartirlo. Borra las exportaciones anteriores.
    public func escribir(en carpetaBase: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let carpeta = carpetaBase.appendingPathComponent("Exportaciones", isDirectory: true)
        try? FileManager.default.removeItem(at: carpeta)
        try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true)
        let fichero = carpeta.appendingPathComponent(Self.nombreDeFichero(fecha: exportado))
        #if os(iOS)
        try codificar().write(to: fichero, options: [.atomic, .completeFileProtection])
        #else
        try codificar().write(to: fichero, options: .atomic)
        #endif
        return fichero
    }
}
