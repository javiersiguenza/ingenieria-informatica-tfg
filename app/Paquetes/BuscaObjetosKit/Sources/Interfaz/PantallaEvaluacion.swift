// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Evaluación (D17): escenario con el que se etiquetan las búsquedas de las pruebas de V05 (lista
// leída de GET /v1/escenarios) y exportación a JSON de todas las búsquedas guardadas en el
// teléfono. Es para quien hace las pruebas, no para el usuario final: solo aparece en Ajustes con el
// modo de pruebas activado. El escenario se elige antes de vendarse los ojos y se recuerda entre
// arranques.

import Datos
import SwiftUI

struct PantallaEvaluacion: View {
    let metricas: RegistroDeMetricasLocal
    @State private var cargando = false
    @State private var aviso: String?
    @State private var exportando = false
    @State private var fichero: URL?

    var body: some View {
        FormularioRastro {
            Section {
                FilaConValor("Escenario actual", valor: metricas.escenario?.nombre ?? "Ninguno")
                // Sin botones desactivados: su gris no llega al contraste de WCAG (auditoría D11). Lo que
                // no se puede hacer no aparece y el pie explica por qué.
                if metricas.envioDisponible, metricas.envioActivo {
                    // Sin indicador de carga: la auditoría lo marca con letra de accesibilidad; el texto
                    // del botón ya dice que está en marcha.
                    Button(cargando ? "Un momento…" : "Leer los escenarios del servidor") {
                        Task { await cargar() }
                    }
                    .disabled(cargando)
                }
                if let aviso {
                    Text(aviso).textoDeApoyo()
                }
            } header: {
                Text("Escenario de evaluación").textoDeApoyo()
            } footer: {
                Text(!metricas.envioDisponible
                     ? "Esta versión de la app no tiene servidor: se puede elegir un escenario ya leído, pero no leer otros."
                     : metricas.envioActivo
                     ? "Las búsquedas que empiecen a partir de ahora se guardan con el escenario elegido. Los escenarios se crean en el servidor."
                     : "Para leer los escenarios hay que activar el envío de métricas en Ajustes → Privacidad.")
                    .textoDeApoyo()
            }

            if !metricas.escenariosDisponibles.isEmpty || metricas.escenario != nil {
                Section {
                    filaDeEscenario(nil)
                    ForEach(opciones) { filaDeEscenario($0) }
                } header: {
                    Text("Elegir escenario").textoDeApoyo()
                }
            }

            Section {
                FilaConValor("Búsquedas guardadas en el teléfono", valor: "\(metricas.estado.recuento.total)")
                if metricas.estado.recuento.total > 0 {
                    Button(exportando ? "Preparando…" : "Preparar la exportación") {
                        Task { await exportar() }
                    }
                    .disabled(exportando)
                } else {
                    Text("Aún no hay búsquedas guardadas que exportar.").textoDeApoyo()
                }
                if let fichero {
                    ShareLink(item: fichero) {
                        Label("Compartir \(fichero.lastPathComponent)", systemImage: "square.and.arrow.up")
                    }
                }
            } header: {
                Text("Exportar las métricas").textoDeApoyo()
            } footer: {
                Text("Fichero JSON con todas las búsquedas guardadas en el teléfono, enviadas o no, con el mismo formato que recibe el servidor. Contiene lo mismo que las métricas: ni imágenes, ni audio, ni lo que dijiste.")
                    .textoDeApoyo()
            }
        }
        .navigationTitle("Evaluación")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if metricas.envioActivo, metricas.escenariosDisponibles.isEmpty { await cargar() }
        }
    }

    /// Los del servidor y, si el elegido no está entre ellos (aún no se han leído), también ese.
    private var opciones: [EscenarioDeEvaluacion] {
        var lista = metricas.escenariosDisponibles
        if let actual = metricas.escenario, !lista.contains(where: { $0.id == actual.id }) { lista.insert(actual, at: 0) }
        return lista
    }

    private func filaDeEscenario(_ escenario: EscenarioDeEvaluacion?) -> some View {
        let elegido = metricas.escenario?.id == escenario?.id
        return Button {
            metricas.elegirEscenario(escenario)
        } label: {
            HStack {
                Text(escenario?.nombre ?? "Ninguno (uso normal)")
                    .foregroundStyle(.primary)
                Spacer()
                if elegido { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
        }
        .accessibilityAddTraits(elegido ? .isSelected : [])
    }

    private func cargar() async {
        cargando = true
        aviso = await metricas.cargarEscenarios()
        if aviso == nil, metricas.escenariosDisponibles.isEmpty {
            aviso = "El servidor no tiene escenarios. Se crean con «python -m plataforma.escenarios crear»."
        }
        cargando = false
    }

    private func exportar() async {
        exportando = true
        defer { exportando = false }
        let info = Bundle.main.infoDictionary
        let version = "\(info?["CFBundleShortVersionString"] as? String ?? "0") (\(info?["CFBundleVersion"] as? String ?? "0"))"
        do {
            fichero = try await metricas.exportar(versionApp: version)
            aviso = nil
        } catch {
            fichero = nil
            aviso = "No se ha podido preparar el fichero."
        }
    }
}
