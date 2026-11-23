// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Almacén local de las búsquedas registradas y cola de envío (AD-12: SwiftData). Cada búsqueda se
// guarda ya codificada, con el mismo JSON que se enviará, y un estado: pendiente, enviada o
// rechazada (el servidor no la admite; se conserva en el teléfono y no se reintenta). Funciona sin
// red: el envío es un paso aparte y opcional (RF-10).

import Foundation
import SwiftData

public enum EstadoDeEnvio: String, Sendable {
    case pendiente, enviada, rechazada
    /// Búsqueda sin terminar, guardada al pasar a segundo plano: ni se envía ni se cuenta.
    case abierta
}

/// Una búsqueda guardada, lista para enviar.
public struct SesionGuardada: Equatable, Sendable {
    public var id: UUID
    /// JSON de la búsqueda (`CodificacionDeMetricas`).
    public var carga: Data

    public init(id: UUID, carga: Data) {
        self.id = id
        self.carga = carga
    }
}

public struct RecuentoDeMetricas: Equatable, Sendable {
    public var total = 0
    public var pendientes = 0
    public var rechazadas = 0

    public init(total: Int = 0, pendientes: Int = 0, rechazadas: Int = 0) {
        self.total = total
        self.pendientes = pendientes
        self.rechazadas = rechazadas
    }
}

public protocol AlmacenDeMetricas: Sendable {
    /// Guarda una búsqueda terminada como pendiente de envío. Guardarla dos veces no la duplica.
    func guardar(_ sesion: SesionDeMetricas) async throws
    /// Guarda (o actualiza) una búsqueda que aún no ha terminado. `guardar` la sustituye al acabar.
    func guardarAbierta(_ sesion: SesionDeMetricas) async throws
    /// Las abiertas de una ejecución anterior pasan a pendientes (se guardaron como canceladas).
    func recuperarAbiertas() async throws
    /// Las pendientes más antiguas, en orden de inicio.
    func pendientes(limite: Int) async throws -> [SesionGuardada]
    func marcar(_ ids: [UUID], como estado: EstadoDeEnvio) async throws
    func recuento() async throws -> RecuentoDeMetricas
    /// Todas las búsquedas guardadas, de la más antigua a la más reciente (análisis y exportación).
    func todas() async throws -> [SesionDeMetricas]
    /// Borra todo lo guardado en el teléfono (derecho de supresión, D16).
    func borrarTodo() async throws
}

@Model
final class BusquedaGuardada {
    @Attribute(.unique) var id: UUID
    var inicio: Date
    var carga: Data
    var estado: String

    init(id: UUID, inicio: Date, carga: Data, estado: String) {
        self.id = id
        self.inicio = inicio
        self.carga = carga
        self.estado = estado
    }
}

@ModelActor
public actor AlmacenSwiftData: AlmacenDeMetricas {
    /// Búsquedas que se conservan en el teléfono; al superarlo se borran las más antiguas.
    public static let maximoGuardadas = 2000

    /// Almacén en un fichero propio dentro de «Application Support», fuera de la copia de
    /// seguridad de iCloud (las métricas no salen del teléfono salvo por el envío que se active).
    public static func enDisco(carpeta: URL? = nil) throws -> AlmacenSwiftData {
        let base = try carpeta ?? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                          appropriateFor: nil, create: true)
        var directorio = base.appendingPathComponent("Metricas", isDirectory: true)
        try FileManager.default.createDirectory(at: directorio, withIntermediateDirectories: true)
        var valores = URLResourceValues()
        valores.isExcludedFromBackup = true
        try? directorio.setResourceValues(valores)
        let configuracion = ModelConfiguration(url: directorio.appendingPathComponent("metricas.store"))
        return AlmacenSwiftData(modelContainer: try ModelContainer(for: BusquedaGuardada.self,
                                                                    configurations: configuracion))
    }

    /// Almacén que no toca el disco (pruebas).
    public static func enMemoria() throws -> AlmacenSwiftData {
        let configuracion = ModelConfiguration(isStoredInMemoryOnly: true)
        return AlmacenSwiftData(modelContainer: try ModelContainer(for: BusquedaGuardada.self,
                                                                    configurations: configuracion))
    }

    public func guardar(_ sesion: SesionDeMetricas) throws {
        try guardar(sesion, estado: .pendiente)
    }

    public func guardarAbierta(_ sesion: SesionDeMetricas) throws {
        try guardar(sesion, estado: .abierta)
    }

    public func recuperarAbiertas() throws {
        let abierta = EstadoDeEnvio.abierta.rawValue
        for fila in try modelContext.fetch(FetchDescriptor<BusquedaGuardada>(predicate: #Predicate { $0.estado == abierta })) {
            fila.estado = EstadoDeEnvio.pendiente.rawValue
        }
        try modelContext.save()
    }

    private func guardar(_ sesion: SesionDeMetricas, estado: EstadoDeEnvio) throws {
        let id = sesion.id
        let carga = try CodificacionDeMetricas.codificar(sesion)
        if let fila = try modelContext.fetch(FetchDescriptor<BusquedaGuardada>(predicate: #Predicate { $0.id == id })).first {
            // Solo se sustituye la que seguía abierta; una terminada no cambia.
            guard fila.estado == EstadoDeEnvio.abierta.rawValue else { return }
            fila.carga = carga
            fila.estado = estado.rawValue
        } else {
            modelContext.insert(BusquedaGuardada(id: sesion.id, inicio: sesion.inicio, carga: carga, estado: estado.rawValue))
            try podar()
        }
        try modelContext.save()
    }

    public func pendientes(limite: Int) throws -> [SesionGuardada] {
        let pendiente = EstadoDeEnvio.pendiente.rawValue
        var consulta = FetchDescriptor<BusquedaGuardada>(predicate: #Predicate { $0.estado == pendiente },
                                                         sortBy: [SortDescriptor(\.inicio)])
        consulta.fetchLimit = limite
        return try modelContext.fetch(consulta).map { SesionGuardada(id: $0.id, carga: $0.carga) }
    }

    public func marcar(_ ids: [UUID], como estado: EstadoDeEnvio) throws {
        guard !ids.isEmpty else { return }
        for fila in try modelContext.fetch(FetchDescriptor<BusquedaGuardada>(predicate: #Predicate { ids.contains($0.id) })) {
            fila.estado = estado.rawValue
        }
        try modelContext.save()
    }

    public func recuento() throws -> RecuentoDeMetricas {
        let pendiente = EstadoDeEnvio.pendiente.rawValue, rechazada = EstadoDeEnvio.rechazada.rawValue
        let abierta = EstadoDeEnvio.abierta.rawValue
        return RecuentoDeMetricas(
            total: try modelContext.fetchCount(FetchDescriptor<BusquedaGuardada>(predicate: #Predicate { $0.estado != abierta })),
            pendientes: try modelContext.fetchCount(FetchDescriptor<BusquedaGuardada>(predicate: #Predicate { $0.estado == pendiente })),
            rechazadas: try modelContext.fetchCount(FetchDescriptor<BusquedaGuardada>(predicate: #Predicate { $0.estado == rechazada })))
    }

    public func todas() throws -> [SesionDeMetricas] {
        let abierta = EstadoDeEnvio.abierta.rawValue
        return try modelContext.fetch(FetchDescriptor<BusquedaGuardada>(predicate: #Predicate { $0.estado != abierta },
                                                                        sortBy: [SortDescriptor(\.inicio)]))
            .compactMap { try? CodificacionDeMetricas.decodificar($0.carga) }
    }

    public func borrarTodo() throws {
        try modelContext.delete(model: BusquedaGuardada.self)
        try modelContext.save()
    }

    private func podar() throws {
        let sobran = try modelContext.fetchCount(FetchDescriptor<BusquedaGuardada>()) + 1 - Self.maximoGuardadas
        guard sobran > 0 else { return }
        var antiguas = FetchDescriptor<BusquedaGuardada>(sortBy: [SortDescriptor(\.inicio)])
        antiguas.fetchLimit = sobran
        for fila in try modelContext.fetch(antiguas) { modelContext.delete(fila) }
    }
}
