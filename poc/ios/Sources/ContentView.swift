// Proyecto desarrollado como parte del Trabajo de Fin de Estudios
// del Grado en Ingeniería Informática de UNIR.

import ARKit
import RealityKit
import SwiftUI

struct ContentView: View {
    @StateObject private var monitor = ObstacleMonitor()
    @State private var hapticos = HapticGuide()
    @State private var avisador = Announcer()
    @State private var vozActiva = true

    var body: some View {
        ZStack(alignment: .bottom) {
            ARViewContainer(monitor: monitor)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            panel
        }
        .onAppear { hapticos.iniciar() }
        .onDisappear { hapticos.detener() }
        .onChange(of: monitor.estado) { anterior, nuevo in
            reaccionar(de: anterior, a: nuevo)
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = monitor.errorSoporte {
                Text(error).font(.headline)
            } else {
                Text(titulo).font(.title2.bold())
                Text(detalle).font(.body.monospacedDigit())
                Toggle("Avisos por voz", isOn: $vozActiva)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colorFondo.opacity(0.85), in: RoundedRectangle(cornerRadius: 16))
        .padding()
        .accessibilityElement(children: .combine)
    }

    private var titulo: String {
        switch monitor.estado.nivel {
        case .desconocido: return monitor.estado.motivo ?? "Sin medida fiable"
        case .libre: return "Camino libre"
        case .precaucion: return "Precaución"
        case .peligro: return "¡Obstáculo muy cerca!"
        }
    }

    private var detalle: String {
        let distancia = monitor.estado.distancia.map { String(format: "%.2f m", $0) } ?? "—"
        let tipo = monitor.estado.tipo ?? "sin clasificar"
        let suelo = monitor.sueloDetectado ? "sí" : "buscando…"
        return "Distancia: \(distancia)\nTipo: \(tipo)\nSuelo detectado: \(suelo)\nAnálisis: \(String(format: "%.1f", monitor.msAnalisis)) ms"
    }

    private var colorFondo: Color {
        switch monitor.estado.nivel {
        case .desconocido: return .gray
        case .libre: return Color(.systemBackground)
        case .precaucion: return .yellow
        case .peligro: return .red
        }
    }

    private func reaccionar(de anterior: EstadoObstaculo, a nuevo: EstadoObstaculo) {
        switch nuevo.nivel {
        case .desconocido:
            // Pulso suave y lento: distinto del silencio de "camino libre".
            hapticos.intensidad = 0.4
            hapticos.intervalo = 1.2
        case .precaucion, .peligro:
            hapticos.intensidad = 1.0
            hapticos.intervalo = nuevo.distancia.flatMap {
                HapticGuide.intervalo(paraDistancia: $0, maxima: monitor.distanciaPrecaucion)
            } ?? 0.08
        case .libre:
            hapticos.intervalo = nil
        }

        guard vozActiva else { return }
        if nuevo.nivel == .desconocido {
            if anterior.nivel != .desconocido, let motivo = nuevo.motivo {
                avisador.decir(motivo)
            }
            return
        }
        guard nuevo.nivel != .libre, let distancia = nuevo.distancia else { return }
        let empeora = nuevo.nivel.rawValue > anterior.nivel.rawValue
        let cambiaTipo = nuevo.tipo != nil && nuevo.tipo != anterior.tipo
        guard empeora || cambiaTipo else { return }
        let que = nuevo.tipo ?? "obstáculo"
        avisador.decir("Cuidado, \(que) a \(Announcer.distanciaHablada(distancia))", urgente: nuevo.nivel == .peligro)
    }
}

struct ARViewContainer: UIViewRepresentable {
    let monitor: ObstacleMonitor

    func makeUIView(context: Context) -> ARView {
        let vista = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        vista.session.delegate = monitor
        monitor.session = vista.session
        if let configuracion = monitor.configuracion() {
            vista.session.run(configuracion)
        }
        return vista
    }

    func updateUIView(_ uiView: ARView, context: Context) {}
}
