// SPDX-License-Identifier: AGPL-3.0-only
// Benchmark de detectores en el dispositivo (tarea T03).
// Proyecto desarrollado como parte del Trabajo de Fin de Estudios del
// Grado en Ingeniería Informática de UNIR.

import SwiftUI

@main
struct BenchmarkApp: App {
    var body: some Scene {
        WindowGroup { VistaBenchmark() }
    }
}

struct VistaBenchmark: View {
    @StateObject private var benchmark = Benchmark()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Mide la latencia de los 9 detectores candidatos (FP16, 640×640). Tarda unos minutos: deja el dispositivo quieto, enchufado y con la pantalla encendida. El resultado se guarda en Archivos › En mi iPhone › Benchmark TFG.")
                        .font(.footnote)
                    Button(benchmark.ejecutando ? "Midiendo…" : "Ejecutar benchmark") { benchmark.ejecutar() }
                        .disabled(benchmark.ejecutando)
                    Text(benchmark.estado).font(.footnote).foregroundStyle(.secondary)
                    if let url = benchmark.urlInforme {
                        ShareLink("Compartir JSON", item: url)
                    }
                }
                Section("Resultados (ms, mediana · p90)") {
                    ForEach(benchmark.medidas) { m in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(m.modelo).font(.body.monospaced())
                                Text("\(m.unidades) · \(m.ruta) · carga \(Int(m.cargaMs)) ms")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(String(format: "%.1f · %.1f", m.medianaMs, m.p90Ms)).font(.body.monospacedDigit())
                        }
                    }
                }
            }
            .navigationTitle("Benchmark TFG")
            .onAppear { if benchmark.autoejecutar { benchmark.ejecutar() } }
        }
    }
}
