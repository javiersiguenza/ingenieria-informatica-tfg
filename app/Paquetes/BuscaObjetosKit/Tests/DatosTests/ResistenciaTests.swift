// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Pruebas de la medición de resistencia (V01): qué se toma de cada tramo de búsqueda y cómo se
// resumen la batería, el estado térmico y la caída de fotogramas por segundo.

import Foundation
import Nucleo
import Testing
@testable import Datos

@Suite("Medición de resistencia")
struct ResistenciaTests {
    static func muestra(_ segundo: Int, termico: String = "nominal", bateria: Double? = nil, enchufado: Bool = false,
                        fps: Double? = nil) -> MuestraDeResistencia {
        var m = MuestraDeResistencia(segundo: segundo, estadoTermico: termico, bateria: bateria, enchufado: enchufado,
                                     memoriaMB: 300, tramo: nil)
        m.fps = fps
        return m
    }

    static func informe(_ muestras: [MuestraDeResistencia]) -> InformeDeResistencia {
        InformeDeResistencia(inicio: Ejemplos.inicio, dispositivo: "iPhone15,3", sistema: "27.0", versionApp: "1.0 (1)",
                             objeto: "ratón", segundosPorTramo: 60, muestras: muestras)
    }

    @Test func laMuestraTomaLosFotogramasYLasLatenciasDelTramo() {
        let tramo = sesion(1)
        let m = MuestraDeResistencia(segundo: 60, estadoTermico: "fair", bateria: 0.8, enchufado: false, memoriaMB: 310,
                                     tramo: tramo)
        #expect(m.fps == tramo.fpsMedio)
        #expect(m.totalP50Ms == tramo.latencia(.total)?.datos["p50_ms"]?.numero)
        #expect(m.totalP95Ms == tramo.latencia(.total)?.datos["p95_ms"]?.numero)
        #expect(m.detectorP50Ms == tramo.latencia(.detector)?.datos["p50_ms"]?.numero)
        #expect(m.fotogramas == 1)
    }

    @Test func sinTramoSoloQuedaElEstadoDelDispositivo() {
        let m = Self.muestra(0, bateria: 1)
        #expect(m.fps == nil && m.totalP50Ms == nil && m.detectorP50Ms == nil && m.fotogramas == nil)
        #expect(m.bateria == 1)
    }

    @Test func elPeorEstadoTermicoEsElMasGrave() {
        let i = Self.informe([Self.muestra(0), Self.muestra(60, termico: "serious"), Self.muestra(120, termico: "fair")])
        #expect(i.peorEstadoTermico == "serious")
        #expect(Self.informe([]).peorEstadoTermico == nil)
    }

    @Test func laBateriaSeExpresaEnPuntosPorHora() throws {
        // 3 puntos en 30 minutos = 6 puntos por hora.
        let i = Self.informe([Self.muestra(0, bateria: 0.80), Self.muestra(900, bateria: 0.79), Self.muestra(1800, bateria: 0.77)])
        #expect(abs(try #require(i.bateriaPorHora) - 6) < 1e-6)
    }

    @Test func enchufadoOSinLecturaNoHayConsumo() {
        #expect(Self.informe([Self.muestra(0, bateria: 0.8), Self.muestra(600, bateria: 0.8, enchufado: true)]).bateriaPorHora == nil)
        #expect(Self.informe([Self.muestra(0), Self.muestra(600)]).bateriaPorHora == nil)
        #expect(Self.informe([Self.muestra(0, bateria: 0.8)]).bateriaPorHora == nil)
    }

    @Test func laDegradacionComparaElUltimoTercioConElPrimero() throws {
        let fps: [Double] = [30, 30, 28, 26, 24, 24]
        let i = Self.informe([Self.muestra(0)] + fps.enumerated().map { Self.muestra(($0.offset + 1) * 60, fps: $0.element) })
        #expect(abs(try #require(i.fpsFinalFrenteAInicial) - 0.8) < 1e-6)
        #expect(Self.informe([Self.muestra(60, fps: 30), Self.muestra(120, fps: 30)]).fpsFinalFrenteAInicial == nil)
    }

    @Test func elInformeSeEscribeYSeVuelveALeerIgual() throws {
        let carpeta = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let i = Self.informe([Self.muestra(0, bateria: 0.9), Self.muestra(60, termico: "fair", bateria: 0.89, fps: 27.5)])
        let url = try i.escribir(en: carpeta)
        #expect(url.lastPathComponent.hasPrefix("resistencia_") && url.pathExtension == "json")
        #expect(try InformeDeResistencia.decodificar(Data(contentsOf: url)) == i)
        // Las claves son las que lee el script de análisis.
        let texto = String(decoding: try i.codificar(), as: UTF8.self)
        for clave in ["estado_termico", "memoria_mb", "segundos_por_tramo", "version_app", "muestras"] {
            #expect(texto.contains("\"\(clave)\""))
        }
    }

    @Test @MainActor func elRegistroRecuerdaLaUltimaBusquedaTerminada() async throws {
        let m = try RegistroLocalTests.Montaje()
        #expect(m.registro.ultimaSesion == nil)
        await m.buscar(1)
        let ultima = try #require(m.registro.ultimaSesion)
        #expect(try await m.almacen.todas().last?.id == ultima.id)
    }

    @Test func elInformeDiceSiLaComprobacionEstabaActivadaYLeeLosAnteriores() throws {
        let informe = InformeDeResistencia(inicio: Date(timeIntervalSince1970: 1_800_000_000), dispositivo: "iPhone15,3",
                                           sistema: "27.2", versionApp: "1.0 (1)", objeto: "ratón",
                                           segundosPorTramo: 60, comprobacionAutomatica: false)
        let json = String(decoding: try informe.codificar(), as: UTF8.self)
        #expect(json.contains("\"comprobacion_automatica\" : false"))
        #expect(try InformeDeResistencia.decodificar(Data(json.utf8)).comprobacionAutomatica == false)
        // Un informe anterior no lleva el campo.
        let antiguo = json.replacingOccurrences(of: "\"comprobacion_automatica\" : false,", with: "")
        #expect(try InformeDeResistencia.decodificar(Data(antiguo.utf8)).comprobacionAutomatica == nil)
    }
}
