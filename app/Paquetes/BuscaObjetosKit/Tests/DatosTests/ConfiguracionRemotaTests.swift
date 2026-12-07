// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Configuración remota (A08): lectura de `GET /v1/configuracion` sin credenciales, comparación de
// versiones, copia en el teléfono para seguir sin red y avisos que se dicen una sola vez.

import Foundation
import Testing
@testable import Datos

@Suite("Configuración remota")
struct ConfiguracionRemotaTests {
    static func preferencias() -> UserDefaults {
        let nombre = "configuracion.\(UUID().uuidString)"
        let p = UserDefaults(suiteName: nombre)!
        p.removePersistentDomain(forName: nombre)
        return p
    }

    @Test func seLeeDelServidorSinNingunaCredencial() async throws {
        RedSimulada.responder("GET config.test/v1/configuracion", .init(estado: 200, cuerpo:
            #"{"mantenimiento":"El servidor para el sábado.","version_minima":"1.2","comprobacion_por_defecto":false}"#))
        let c = try await ClienteTests.cliente("config.test").configuracion()
        #expect(c == ConfiguracionRemota(mantenimiento: "El servidor para el sábado.", versionMinima: "1.2", comprobacionPorDefecto: false))
        let peticion = try #require(RedSimulada.peticion("GET config.test/v1/configuracion"))
        #expect(peticion.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(peticion.httpBody == nil)
    }

    @Test func sinAvisosElServidorMandaNulos() async throws {
        RedSimulada.responder("GET vacia.test/v1/configuracion", .init(estado: 200, cuerpo:
            #"{"mantenimiento":null,"version_minima":null,"comprobacion_por_defecto":true}"#))
        let c = try await ClienteTests.cliente("vacia.test").configuracion()
        #expect(c == .deFabrica)
        #expect(c.avisos(versionApp: "1.0").isEmpty)
    }

    @Test func unaRespuestaIlegibleEsUnFalloDeRed() async throws {
        RedSimulada.responder("GET rota.test/v1/configuracion", .init(estado: 200, cuerpo: "<html>"))
        await #expect(throws: ErrorDePlataforma.red) { try await ClienteTests.cliente("rota.test").configuracion() }
    }

    @Test(arguments: [
        ("1.0", "1.2", true), ("1.1.9", "1.2", true), ("1.2", "1.2", false), ("1.2.0", "1.2", false),
        ("1.2", "1.2.1", true), ("1.10", "1.9", false), ("2.0", "1.9.9", false), ("0.9", "1", true),
        ("1.0", "uno", false), ("1.0", "", false), ("beta", "1.2", false), ("1.0", "1..2", false),
    ])
    func comparaLasVersionesPorComponentes(instalada: String, minima: String, recomienda: Bool) {
        let c = ConfiguracionRemota(mantenimiento: nil, versionMinima: minima, comprobacionPorDefecto: true)
        #expect(c.recomiendaActualizar(versionApp: instalada) == recomienda)
    }

    @Test func sinVersionMinimaNoSeRecomiendaNada() {
        #expect(!ConfiguracionRemota.deFabrica.recomiendaActualizar(versionApp: "0.1"))
    }

    @Test func losAvisosVanEnOrdenYSinTextoVacio() {
        var c = ConfiguracionRemota(mantenimiento: "  Parada el sábado.\n", versionMinima: "2.0", comprobacionPorDefecto: true)
        #expect(c.avisos(versionApp: "1.0") == ["Parada el sábado.", "Hay una versión más reciente de Rastro. Conviene actualizarla."])
        c.mantenimiento = "   "
        #expect(c.avisos(versionApp: "2.0").isEmpty)
    }

    @MainActor @Test func reciénInstaladaValeLaDeFabricaYNoPideNadaSinPlataforma() async {
        let gestor = GestorDeConfiguracion(preferencias: Self.preferencias(), versionApp: "1.0", leer: nil)
        #expect(gestor.actual == .deFabrica)
        #expect(!gestor.recibida)
        #expect(await gestor.actualizar() == false)
        #expect(gestor.avisos.isEmpty)
    }

    @MainActor @Test func guardaLoRecibidoYSinRedSigueConLoUltimo() async {
        let p = Self.preferencias()
        let recibida = ConfiguracionRemota(mantenimiento: "Parada el sábado.", versionMinima: nil, comprobacionPorDefecto: false)
        let primero = GestorDeConfiguracion(preferencias: p, versionApp: "1.0") { recibida }
        #expect(await primero.actualizar())
        #expect(primero.actual == recibida)

        // Otro arranque, sin red: se parte de lo guardado y el fallo no lo borra.
        let segundo = GestorDeConfiguracion(preferencias: p, versionApp: "1.0") { throw ErrorDePlataforma.red }
        #expect(segundo.recibida)
        #expect(segundo.actual == recibida)
        #expect(await segundo.actualizar() == false)
        #expect(segundo.actual == recibida)
        #expect(segundo.avisos == ["Parada el sábado."])
    }

    @MainActor @Test func alQuitarElAvisoEnElServidorDesapareceDeLaApp() async {
        let p = Self.preferencias()
        let conAviso = GestorDeConfiguracion(preferencias: p, versionApp: "1.0") {
            ConfiguracionRemota(mantenimiento: "Parada el sábado.", versionMinima: nil, comprobacionPorDefecto: true)
        }
        await conAviso.actualizar()
        let sinAviso = GestorDeConfiguracion(preferencias: p, versionApp: "1.0") { .deFabrica }
        #expect(sinAviso.avisos == ["Parada el sábado."])
        await sinAviso.actualizar()
        #expect(sinAviso.avisos.isEmpty)
    }

    @MainActor @Test func cadaAvisoSeDiceUnaSolaVezPorArranque() async {
        let caja = Caja(ConfiguracionRemota(mantenimiento: "Parada el sábado.", versionMinima: "3.0", comprobacionPorDefecto: true))
        let gestor = GestorDeConfiguracion(preferencias: Self.preferencias(), versionApp: "1.0") { caja.valor }
        await gestor.actualizar()
        #expect(gestor.avisosPorDecir().count == 2)
        await gestor.actualizar()
        #expect(gestor.avisosPorDecir().isEmpty)
        // Un aviso distinto sí se dice; el que sigue igual, no.
        caja.valor.mantenimiento = "Parada el domingo."
        await gestor.actualizar()
        #expect(gestor.avisosPorDecir() == ["Parada el domingo."])
        #expect(gestor.avisos.count == 2)
    }
}

/// Valor que la prueba cambia entre dos lecturas del «servidor».
final class Caja<T>: @unchecked Sendable {
    private let cerrojo = NSLock()
    private var contenido: T
    init(_ valor: T) { contenido = valor }
    var valor: T {
        get { cerrojo.withLock { contenido } }
        set { cerrojo.withLock { contenido = newValue } }
    }
}
