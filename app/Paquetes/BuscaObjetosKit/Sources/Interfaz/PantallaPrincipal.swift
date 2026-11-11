// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Pantalla principal. En D01 muestra la cámara y el estado de obstáculos; los controles de búsqueda
// por voz (D07) y la accesibilidad completa con VoiceOver (D11) se añaden en sus tareas.

import ARKit
import Nucleo
import RealityKit
import SwiftUI

public struct PantallaPrincipal: View {
    @State private var coordinador = CoordinadorDeBusqueda()

    public init() {}

    public var body: some View {
        ZStack {
            VistaAR(coordinador: coordinador)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            VStack {
                Spacer()
                panel
            }
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = coordinador.errorSoporte {
                Text(error).font(.headline)
            } else {
                Text(titulo).font(.title2.bold())
                Text(detalle).font(.body.monospacedDigit())
                Toggle("Avisos por voz", isOn: $coordinador.vozActiva)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colorFondo.opacity(0.85), in: RoundedRectangle(cornerRadius: 16))
        .padding()
        .padding(.bottom, 20)
        .accessibilityElement(children: .combine)
    }

    private var titulo: String {
        let estado = coordinador.obstaculo
        switch estado.nivel {
        case .desconocido: return estado.motivo ?? "Sin medida fiable"
        case .libre: return "Camino libre"
        case .precaucion: return "Precaución"
        case .peligro: return "¡Obstáculo muy cerca!"
        }
    }

    private var detalle: String {
        let estado = coordinador.obstaculo
        let distancia = estado.distancia.map { String(format: "%.2f m", $0) } ?? "—"
        let tipo = estado.tipo ?? "sin clasificar"
        return "Obstáculo: \(distancia) · \(tipo)\nAnálisis LiDAR: "
            + String(format: "%.1f ms", coordinador.msAnalisisObstaculos)
    }

    private var colorFondo: Color {
        switch coordinador.obstaculo.nivel {
        case .desconocido: return .gray
        case .libre: return Color(.systemBackground)
        case .precaucion: return .yellow
        case .peligro: return .red
        }
    }
}

/// Vista de cámara de RealityKit; su ARSession la gestiona SesionAR a través del coordinador.
struct VistaAR: UIViewRepresentable {
    let coordinador: CoordinadorDeBusqueda

    func makeUIView(context: Context) -> ARView {
        let vista = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        coordinador.arrancar(vista.session)
        return vista
    }

    func updateUIView(_ uiView: ARView, context: Context) {}

    static func dismantleUIView(_ uiView: ARView, coordinator: ()) {
        uiView.session.pause()
    }
}
