// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Pruebas de D17: escenario de evaluación con el que se etiquetan las búsquedas (leído del
// servidor, recordado entre arranques, solo con el envío activado) y exportación a JSON de las
// búsquedas guardadas en el teléfono.

import Foundation
import Nucleo
import Testing
@testable import Datos

@Suite("Evaluación: escenarios y exportación")
@MainActor
struct EvaluacionTests {
    typealias Montaje = RegistroLocalTests.Montaje
    static let mesa = EscenarioDeEvaluacion(id: 1, nombre: "ratón sobre la mesa")
    static let funda = EscenarioDeEvaluacion(id: 2, nombre: "ratón y funda de AirPods")

    @Test func lasBusquedasSeEtiquetanConElEscenarioElegido() async throws {
        let m = try Montaje()
        await m.buscar(1)
        m.registro.elegirEscenario(Self.funda)
        await m.buscar(2)
        m.registro.elegirEscenario(nil)
        await m.buscar(1)
        #expect(try await m.almacen.todas().map(\.escenarioID) == [nil, 2, 2, nil])
    }

    @Test func laBusquedaEnCursoConservaSuEscenario() async throws {
        let m = try Montaje()
        m.registro.elegirEscenario(Self.mesa)
        m.registro.iniciarBusqueda(Ejemplos.gafas, preparacion: [:])
        m.registro.elegirEscenario(Self.funda)
        m.registro.finalizarBusqueda(.encontrado)
        await m.registro.esperarGuardado()
        #expect(try await m.almacen.todas().map(\.escenarioID) == [1])
    }

    @Test func elEscenarioSeRecuerdaEntreArranques() throws {
        let preferencias = RegistroLocalTests.preferencias()
        try Montaje(preferencias: preferencias).registro.elegirEscenario(Self.funda)
        #expect(try Montaje(preferencias: preferencias).registro.escenario == Self.funda)
    }

    @Test func sinEnvioActivadoNoSePidenLosEscenarios() async throws {
        let m = try Montaje()
        await m.servidor.ponerEscenarios([Self.mesa])
        let aviso = try #require(await m.registro.cargarEscenarios())
        #expect(aviso.contains("Privacidad"))
        #expect(await m.servidor.peticionesDeEscenarios.isEmpty)
        #expect(await m.servidor.registros == 0)
        #expect(m.registro.escenariosDisponibles.isEmpty)
    }

    @Test func sinPlataformaNoHayEscenarios() async {
        let registro = RegistroDeMetricasLocal(almacen: nil, cola: nil,
                                               ajustes: AjustesDeMetricas(preferencias: RegistroLocalTests.preferencias()))
        #expect(await registro.cargarEscenarios() != nil)
    }

    @Test func conElEnvioActivadoLeeLosEscenariosConElTokenDeLaInstalacion() async throws {
        let m = try Montaje()
        await m.servidor.ponerEscenarios([Self.mesa, Self.funda])
        m.registro.activarEnvio(aceptando: TextoDePrivacidad.version)
        #expect(await m.registro.cargarEscenarios() == nil)
        #expect(m.registro.escenariosDisponibles == [Self.mesa, Self.funda])
        #expect(await m.servidor.registros == 1)
        #expect(await m.servidor.peticionesDeEscenarios == ["token-1"])
    }

    @Test func conUnTokenQueYaNoValeSeRegistraOtraInstalacionYSeReintenta() async throws {
        let m = try Montaje()
        try m.secretos.guardar("token-viejo", clave: ClaveDeSecreto.tokenDeDispositivo)
        await m.servidor.caducar("token-viejo")
        await m.servidor.ponerEscenarios([Self.mesa])
        m.registro.activarEnvio(aceptando: TextoDePrivacidad.version)
        #expect(await m.registro.cargarEscenarios() == nil)
        #expect(await m.servidor.peticionesDeEscenarios == ["token-viejo", "token-1"])
        #expect(m.registro.escenariosDisponibles == [Self.mesa])
    }

    @Test func unEscenarioQueYaNoExisteEnElServidorSeQuita() async throws {
        // El servidor rechazaría (422) el lote entero con un escenario inexistente.
        let m = try Montaje()
        m.registro.elegirEscenario(Self.funda)
        await m.servidor.ponerEscenarios([Self.mesa])
        m.registro.activarEnvio(aceptando: TextoDePrivacidad.version)
        let aviso = try #require(await m.registro.cargarEscenarios())
        #expect(aviso.contains(Self.funda.nombre))
        #expect(m.registro.escenario == nil)
        #expect(AjustesDeMetricas(preferencias: m.preferencias).escenario == nil)
    }

    @Test func sinRedSeAvisaYSeConservaElEscenario() async throws {
        let m = try Montaje()
        m.registro.elegirEscenario(Self.mesa)
        await m.servidor.fallarRegistro(.red)
        m.registro.activarEnvio(aceptando: TextoDePrivacidad.version)
        let aviso = try #require(await m.registro.cargarEscenarios())
        #expect(aviso.contains("sin conexión"))
        #expect(m.registro.escenario == Self.mesa)
    }

    // MARK: - Exportación

    @Test func exportaTodasLasBusquedasEnviadasONoConElFormatoDelServidor() async throws {
        let m = try Montaje()
        m.registro.elegirEscenario(Self.mesa)
        await m.buscar(2)
        m.registro.activarEnvio(aceptando: TextoDePrivacidad.version)
        _ = await m.cola.enviarPendientes()
        m.registro.desactivarEnvio()
        await m.buscar(1)

        let fichero = try #require(try await m.registro.exportar(versionApp: "1.0 (7)"))
        defer { try? FileManager.default.removeItem(at: fichero.deletingLastPathComponent()) }
        #expect(fichero.lastPathComponent.hasPrefix("metricas-"))
        #expect(fichero.pathExtension == "json")
        let datos = try Data(contentsOf: fichero)
        let exportacion = try ExportacionDeMetricas.decodificar(datos)
        #expect(exportacion.formato == ExportacionDeMetricas.formatoActual)
        #expect(exportacion.versionApp == "1.0 (7)")
        #expect(exportacion.sesiones == (try await m.almacen.todas()))
        #expect(exportacion.sesiones.map(\.escenarioID) == [1, 1, 1])

        // Cada búsqueda lleva las mismas claves que un lote, para analizarlas con el mismo código.
        let json = try #require(try JSONSerialization.jsonObject(with: datos) as? [String: Any])
        #expect(Set(json.keys) == ["formato", "exportado", "version_app", "sesiones"])
        let primera = try #require((json["sesiones"] as? [[String: Any]])?.first)
        let lote = try #require(try JSONSerialization.jsonObject(
            with: CodificacionDeMetricas.codificar(exportacion.sesiones[0])) as? [String: Any])
        #expect(Set(primera.keys) == Set(lote.keys))
        #expect(primera["escenario_id"] as? Int == 1)
    }

    @Test func noExportaBusquedasSinTerminar() async throws {
        let m = try Montaje()
        await m.buscar(1)
        m.registro.iniciarBusqueda(Ejemplos.gafas, preparacion: [:])
        m.registro.pausarBusqueda()
        await m.registro.esperarGuardado()
        let fichero = try #require(try await m.registro.exportar(versionApp: "1"))
        defer { try? FileManager.default.removeItem(at: fichero.deletingLastPathComponent()) }
        #expect(try ExportacionDeMetricas.decodificar(Data(contentsOf: fichero)).sesiones.count == 1)
    }

    @Test func sinAlmacenNoHayNadaQueExportar() async throws {
        let registro = RegistroDeMetricasLocal(almacen: nil, cola: nil,
                                               ajustes: AjustesDeMetricas(preferencias: RegistroLocalTests.preferencias()))
        #expect(try await registro.exportar(versionApp: "1") == nil)
    }

    @Test func elNombreDelFicheroLlevaLaHoraLocal() throws {
        let zona = try #require(TimeZone(identifier: "Europe/Madrid"))
        // 2026-11-29 17:30 UTC = 18:30 en Madrid.
        let fecha = Date(timeIntervalSince1970: 1_795_973_400)
        #expect(ExportacionDeMetricas.nombreDeFichero(fecha: fecha, zona: zona) == "metricas-20261129-1830.json")
    }

    @Test func unaExportacionNuevaSustituyeALaAnterior() throws {
        let carpeta = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let a = try ExportacionDeMetricas(sesiones: [sesion(1)], exportado: Ejemplos.inicio, versionApp: "1").escribir(en: carpeta)
        let b = try ExportacionDeMetricas(sesiones: [], exportado: Ejemplos.inicio.addingTimeInterval(120), versionApp: "1")
            .escribir(en: carpeta)
        #expect(a != b)
        #expect(!FileManager.default.fileExists(atPath: a.path))
        #expect(try ExportacionDeMetricas.decodificar(Data(contentsOf: b)).sesiones.isEmpty)
    }
}
