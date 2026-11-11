// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only

import ARKit
import Combine
import RealityKit
import SwiftUI

struct ContentView: View {
    @StateObject private var monitor = ObstacleMonitor()
    @StateObject private var detector = DetectorHolder()
    @State private var hapticos = HapticGuide()
    @State private var avisador = Announcer()
    @State private var vozActiva = true
    @State private var ultimoAvisoObjeto = Date.distantPast

    var body: some View {
        GeometryReader { geometria in
            ZStack {
                ARViewContainer(monitor: monitor, detector: detector.detector)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
                if let detectorCargado = detector.detector {
                    CapaDeteccion(detector: detectorCargado)
                }
                VStack {
                    barraBusqueda
                    Spacer()
                    panel
                }
            }
            .onAppear { detector.detector?.tamanoVista = geometria.size }
            .onChange(of: geometria.size) { _, nuevo in detector.detector?.tamanoVista = nuevo }
        }
        .ignoresSafeArea()
        .onAppear { hapticos.iniciar() }
        .onDisappear { hapticos.detener() }
        .onChange(of: monitor.estado) { anterior, nuevo in
            reaccionar(de: anterior, a: nuevo)
        }
        .onReceive(detector.detector?.$deteccion.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()) { nueva in
            avisarObjeto(nueva)
        }
    }

    // MARK: - Búsqueda de objetos

    @ViewBuilder private var barraBusqueda: some View {
        if let detector = detector.detector {
            BarraBusqueda(detector: detector)
                .padding(.top, 60)
                .padding(.horizontal)
        } else {
            Text("No se pudo cargar el detector").padding().background(.red, in: RoundedRectangle(cornerRadius: 12))
                .padding(.top, 60)
        }
    }

    private func avisarObjeto(_ deteccion: Deteccion?) {
        guard vozActiva, let deteccion, let detector = detector.detector,
              monitor.estado.nivel != .peligro,
              Date().timeIntervalSince(ultimoAvisoObjeto) > 3 else { return }
        var frase = "\(detector.consulta.es.capitalized), \(deteccion.direccion)"
        if let distancia = deteccion.distancia {
            frase += ", a \(Announcer.distanciaHablada(distancia))"
        }
        avisador.decir(frase)
        ultimoAvisoObjeto = Date()
    }

    // MARK: - Obstáculos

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
        .padding(.bottom, 20)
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
        return "Obstáculo: \(distancia) · \(tipo)\nAnálisis LiDAR: \(String(format: "%.1f", monitor.msAnalisis)) ms"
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

/// Mantiene el detector (que puede no cargarse) con el ciclo de vida de la vista.
final class DetectorHolder: ObservableObject {
    let detector = ObjectDetector()
}

/// Caja del objeto detectado; observa el detector para redibujarse en cada detección.
struct CapaDeteccion: View {
    @ObservedObject var detector: ObjectDetector

    var body: some View {
        if let deteccion = detector.deteccion {
            let etiqueta = String(format: "%@ %.2f", detector.consulta.es, deteccion.puntuacion)
                + (deteccion.distancia.map { String(format: " · %.2f m", $0) } ?? "")
            Rectangle()
                .stroke(Color.green, lineWidth: 4)
                .frame(width: deteccion.rectVista.width, height: deteccion.rectVista.height)
                .overlay(alignment: .topLeading) {
                    Text(etiqueta).font(.caption.bold()).padding(4)
                        .background(Color.green).foregroundStyle(.black).offset(y: -24)
                }
                .position(x: deteccion.rectVista.midX, y: deteccion.rectVista.midY)
                .accessibilityHidden(true)
        }
    }
}

struct BarraBusqueda: View {
    @ObservedObject var detector: ObjectDetector

    var body: some View {
        HStack {
            Menu {
                Picker("Buscar", selection: $detector.consulta) {
                    ForEach(detector.consultas, id: \.self) { Text($0.es).tag($0) }
                }
            } label: {
                Label("Buscar: \(detector.consulta.es)", systemImage: "magnifyingglass")
                    .font(.headline)
            }
            Spacer()
            Text(String(format: "%.0f ms · %.0f Hz\nmáx %.3f · desc. %d", detector.msDetector, detector.hzDetector,
                        detector.mejorPuntuacion, detector.descartadosPorTamano))
                .font(.caption.monospacedDigit())
                .multilineTextAlignment(.trailing)
                .accessibilityLabel("Detector \(Int(detector.msDetector)) milisegundos")
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

struct ARViewContainer: UIViewRepresentable {
    let monitor: ObstacleMonitor
    let detector: ObjectDetector?

    func makeUIView(context: Context) -> ARView {
        let vista = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        vista.session.delegate = monitor
        monitor.session = vista.session
        if let detector {
            monitor.alRecibirFotograma = { [weak detector] frame in detector?.procesar(frame) }
        }
        if let configuracion = monitor.configuracion() {
            vista.session.run(configuracion)
        }
        return vista
    }

    func updateUIView(_ uiView: ARView, context: Context) {}
}
