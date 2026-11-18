// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Pantalla principal: cámara, estado de obstáculos y, en modo de pruebas, selector del objeto con la
// caja detectada y los tiempos del detector. La búsqueda se pide por voz (D07: botón «Hablar» o
// Magic Tap); el selector queda como modo de pruebas. La búsqueda termina con «Lo tengo» (botón, voz,
// o Magic Tap cuando la app pregunta «¿Lo tienes?», D15). La accesibilidad completa llega con D11.

import ARKit
import Consulta
import Datos
import Nucleo
import Percepcion
import RealityKit
import SwiftUI
import Translation
import Verificacion

public struct PantallaPrincipal: View {
    @State private var coordinador: CoordinadorDeBusqueda
    @State private var voz: ControladorDeVoz
    @State private var rutaLenta: ControladorDeRutaLenta
    @Environment(\.scenePhase) private var fase

    public init() {
        let coordinador = CoordinadorDeBusqueda.desdeElPaqueteDeLaApp()
        _coordinador = State(initialValue: coordinador)
        let voz = ControladorDeVoz(coordinador: coordinador)
        let rutaLenta = ControladorDeRutaLenta(coordinador: coordinador,
                                               verificador: CoordinadorDeBusqueda.verificadorDelPaqueteDeLaApp())
        voz.rutaLenta = rutaLenta
        _voz = State(initialValue: voz)
        _rutaLenta = State(initialValue: rutaLenta)
    }

    public var body: some View {
        ZStack {
            VistaAR(coordinador: coordinador)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            CajaDeteccion(coordinador: coordinador)
                .ignoresSafeArea()
            VStack {
                BarraBusqueda(coordinador: coordinador)
                    .padding(.horizontal)
                Spacer()
                if rutaLenta.disponible { BotonesRutaLenta(rutaLenta: rutaLenta, hayBusqueda: coordinador.consulta != nil) }
                if coordinador.estado != .reposo { BotonLoTengo(coordinador: coordinador) }
                BotonHablar(voz: voz)
                panel
            }
        }
        // Magic Tap (doble toque con dos dedos con VoiceOver): hablar desde cualquier punto (D07) o,
        // si la app acaba de preguntar «¿Lo tienes?», confirmar que se tiene el objeto (D15).
        .accessibilityAction(.magicTap) {
            if coordinador.preguntaPendiente { coordinador.confirmarEncontrado() } else { voz.alternar() }
        }
        // Al volver a primer plano se envían las métricas pendientes, si el envío está activado (D12).
        .onChange(of: fase) { _, nueva in
            if nueva == .active { coordinador.metricasLocales?.enviarPendientes() }
            // El modelo de la ruta lenta ocupa cientos de MB: fuera de primer plano se suelta (D14).
            if nueva == .background { rutaLenta.liberar() }
        }
        // Medición de la ruta lenta en el iPhone sin intervención (D14): -MedirRutaLenta 10
        .task {
            let argumentos = ProcessInfo.processInfo.arguments
            if let i = argumentos.firstIndex(of: "-MedirRutaLenta") {
                let n = argumentos.indices.contains(i + 1) ? Int(argumentos[i + 1]) ?? 10 : 10
                await rutaLenta.medir(repeticiones: n)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            rutaLenta.liberar()
        }
        // Descarga única del par español → inglés para objetos fuera del diccionario (D06). El sistema
        // muestra su hoja de descarga al llamar a prepareTranslation().
        .translationTask(configuracionDescarga) { sesion in
            do {
                try await sesion.prepareTranslation()
                voz.descargaDeIdiomaTerminada(await TraductorApple.idiomasInstalados())
            } catch {
                voz.descargaDeIdiomaTerminada(false)
            }
        }
    }

    /// Solo hay configuración (y por tanto tarea) cuando el controlador de voz pide la descarga.
    private var configuracionDescarga: TranslationSession.Configuration? {
        voz.pedirDescargaDeIdioma
            ? TranslationSession.Configuration(source: TraductorApple.origen, target: TraductorApple.destino)
            : nil
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = coordinador.errorSoporte {
                Text(error).font(.headline)
            } else {
                Text(titulo).font(.title2.bold())
                Text(detalle).font(.body.monospacedDigit())
                Toggle("Avisos por voz", isOn: $coordinador.vozActiva)
                Toggle("Sonido de guiado", isOn: $coordinador.sonidoActivo)
                if let metricas = coordinador.metricasLocales {
                    // Envío opcional y desactivado por defecto (RF-10); el texto informativo y la
                    // opción de borrar llegan con la pantalla de privacidad (D16).
                    Toggle("Enviar métricas anónimas", isOn: Binding(get: { metricas.envioActivo },
                                                                    set: { metricas.envioActivo = $0 }))
                        .disabled(!metricas.envioDisponible)
                    Text(textoDeMetricas(metricas)).font(.caption.monospacedDigit())
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colorFondo.opacity(0.85), in: RoundedRectangle(cornerRadius: 16))
        .padding()
        .padding(.bottom, 20)
        .accessibilityElement(children: .combine)
    }

    private func textoDeMetricas(_ metricas: RegistroDeMetricasLocal) -> String {
        let r = metricas.estado.recuento
        var texto = "Métricas: \(r.total) búsquedas guardadas en el teléfono"
        if metricas.envioDisponible {
            texto += " · \(r.pendientes) por enviar" + (r.rechazadas > 0 ? " · \(r.rechazadas) no admitidas" : "")
        } else {
            texto += " · sin plataforma configurada"
        }
        if let ultima = metricas.estado.ultimaBusqueda { texto += "\nÚltima: \(ultima)" }
        if let envio = metricas.estado.ultimoEnvio { texto += "\nEnvío: \(envio)" }
        return texto
    }

    private var guiando: Bool {
        [.guiando, .inspeccion, .fueraDeEncuadre].contains(coordinador.estado)
    }

    private var titulo: String {
        if coordinador.preguntaPendiente, let consulta = coordinador.consulta {
            return "¿Tienes \(consulta.nombre)? Pulsa «Lo tengo»"
        }
        if guiando, let consulta = coordinador.consulta {
            // Sin detección en este fotograma se guía con el ancla 3D (D08).
            if coordinador.deteccion == nil, let ancla = coordinador.ancla {
                let prefijo = coordinador.estado == .fueraDeEncuadre ? "Fuera de encuadre: " : "Con el ancla: "
                return prefijo + consulta.nombre + String(format: " a %.2f m, ", ancla.distancia) + ancla.direccion.hablada
            }
            let distancia = coordinador.deteccion?.distancia.map { String(format: " a %.2f m", $0) } ?? ""
            return (coordinador.estado == .inspeccion ? "Muy cerca: " : "Guiando: ") + consulta.nombre + distancia
        }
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
        let ancla = coordinador.ancla.map {
            String(format: "\nAncla 3D: %.2f m · %+.0f° horiz. · %+.0f° vert.", $0.distancia,
                   $0.azimut * 180 / .pi, $0.elevacion * 180 / .pi)
        } ?? ""
        // Modo inspección (D10): de dónde sale la altura de referencia y cuánto sobresale el obstáculo.
        let apoyo = coordinador.apoyo.map { apoyo -> String in
            let plano = apoyo.alturaDelPlano.map { String(format: "plano %.0f cm bajo el objeto", (apoyo.objeto.y - $0) * 100) }
                ?? "sin plano"
            let cima = estado.alturaCima.map {
                String(format: " · obstáculo %+.0f cm (tope %+.0f)", ($0 - apoyo.objeto.y) * 100, (apoyo.tope - apoyo.objeto.y) * 100)
            } ?? ""
            return "\nApoyo: \(plano)\(cima)"
        } ?? ""
        return "Obstáculo: \(distancia) · \(tipo)\nAnálisis LiDAR: "
            + String(format: "%.1f ms", coordinador.msAnalisisObstaculos) + ancla + apoyo
            + "\n" + coordinador.estadoCodificador + "\n" + rutaLenta.estado
            + "\n" + textoDeFin
            + "\n" + (voz.transcripcion.map { "Oído: «\($0)»\n" } ?? "") + voz.estado
    }

    /// Diagnóstico del fin de la búsqueda (D15): preguntas automáticas y cómo acabó la última.
    private var textoDeFin: String {
        let p = coordinador.preguntasDeFin
        let preguntas = "Fin: ¿lo tienes? ×\(p.values.reduce(0, +)) (oclusión \(p[.oclusion] ?? 0), movido \(p[.desplazado] ?? 0))"
        return preguntas + (coordinador.ultimoFin.map { " · última: \($0)" } ?? "")
    }

    private var colorFondo: Color {
        if coordinador.preguntaPendiente { return .orange }
        if guiando { return .green }
        switch coordinador.obstaculo.nivel {
        case .desconocido: return .gray
        case .libre: return Color(.systemBackground)
        case .precaucion: return .yellow
        case .peligro: return .red
        }
    }
}

/// Botón grande para pedir el objeto por voz; con VoiceOver también vale el Magic Tap.
struct BotonHablar: View {
    let voz: ControladorDeVoz

    var body: some View {
        Button { voz.alternar() } label: {
            Label(voz.escuchando ? "Escuchando… (toca para parar)" : "Hablar",
                  systemImage: voz.escuchando ? "waveform" : "mic.fill")
                .font(.title2.bold())
                .frame(maxWidth: .infinity, minHeight: 64)
        }
        .buttonStyle(.borderedProminent)
        .tint(voz.escuchando ? .red : .blue)
        .padding(.horizontal)
        .accessibilityHint("Di qué objeto buscas, por ejemplo: dónde están mis gafas")
    }
}

/// «Lo tengo» (D15): la búsqueda solo termina con éxito cuando el usuario lo confirma. Se resalta
/// cuando la app pregunta «¿Lo tienes?».
struct BotonLoTengo: View {
    let coordinador: CoordinadorDeBusqueda

    var body: some View {
        Button { coordinador.confirmarEncontrado() } label: {
            Label("Lo tengo", systemImage: "hand.raised.fill")
                .font(.title2.bold())
                .frame(maxWidth: .infinity, minHeight: coordinador.preguntaPendiente ? 80 : 56)
        }
        .buttonStyle(.borderedProminent)
        .tint(coordinador.preguntaPendiente ? .orange : .green)
        .padding(.horizontal)
        .accessibilityHint("Termina la búsqueda: ya tienes el objeto en la mano")
    }
}

/// Ruta lenta (D14): «¿Es esto?» comprueba lo detectado con el modelo de visión y lenguaje y
/// «¿Qué hay?» describe lo que enfoca la cámara. También se piden por voz.
struct BotonesRutaLenta: View {
    let rutaLenta: ControladorDeRutaLenta
    let hayBusqueda: Bool

    var body: some View {
        HStack {
            Button { rutaLenta.verificar() } label: {
                Label("¿Es esto?", systemImage: "questionmark.circle.fill")
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .disabled(!hayBusqueda)
            .accessibilityHint("Comprueba con el modelo de visión si lo que tienes delante es lo que buscas")
            Button { rutaLenta.describir() } label: {
                Label("¿Qué hay?", systemImage: "text.viewfinder")
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .accessibilityHint("Describe lo que enfoca la cámara")
        }
        .font(.headline)
        .buttonStyle(.bordered)
        .disabled(rutaLenta.ocupado)
        .padding(.horizontal)
    }
}

/// Selector del objeto (modo de pruebas) y diagnóstico del detector.
struct BarraBusqueda: View {
    let coordinador: CoordinadorDeBusqueda
    @State private var pidiendoTexto = false
    @State private var textoLibre = ""

    var body: some View {
        HStack(alignment: .top) {
            if !coordinador.detectorDisponible || coordinador.objetos.isEmpty {
                Text("Detector no disponible: falta el modelo o el diccionario en la app").font(.headline)
            } else {
                // Selector de pruebas hasta que llegue la voz (D07): un submenú por categoría,
                // porque el diccionario tiene más de cien objetos.
                Menu {
                    ForEach(coordinador.grupos) { grupo in
                        Menu(grupo.categoria) {
                            ForEach(grupo.nombres, id: \.self) { objeto in
                                Button(objeto) { coordinador.buscar(objeto) }
                            }
                        }
                    }
                    // Objetos fuera del diccionario (codificador de respaldo, D05). En inglés hasta
                    // que llegue la traducción (D06).
                    Button("Otro objeto (en inglés)…", systemImage: "character.cursor.ibeam") { pidiendoTexto = true }
                        .disabled(!coordinador.codificadorListo)
                } label: {
                    Label(coordinador.consulta.map { "Buscando: \($0.nombre)" } ?? "Buscar objeto",
                          systemImage: "magnifyingglass")
                        .font(.headline)
                }
                if coordinador.estado != .reposo {
                    Button("Parar", systemImage: "xmark.circle.fill") { coordinador.cancelar() }
                        .labelStyle(.iconOnly)
                        .font(.title2)
                }
                Spacer()
                if coordinador.estado != .reposo {
                    let d = coordinador.diagnostico
                    Text(String(format: "%.0f ms (prep %.1f · modelo %.0f) · %.0f Hz\nmáx %.3f · desc. %d",
                                d.msTotal, d.msPreparacion, d.msModelo, d.hz, d.mejorPuntuacion,
                                d.descartadosPorTamano))
                        .font(.caption.monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .alert("Buscar otro objeto", isPresented: $pidiendoTexto) {
            TextField("p. ej. stapler, red mug", text: $textoLibre)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Buscar") {
                let texto = textoLibre.trimmingCharacters(in: .whitespacesAndNewlines)
                if !texto.isEmpty { coordinador.buscarTexto(texto) }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Descripción en inglés; el vector lo calcula el codificador del dispositivo.")
        }
    }
}

/// Caja del objeto detectado sobre la cámara (solo visual; la persona ciega recibe voz y vibración).
struct CajaDeteccion: View {
    let coordinador: CoordinadorDeBusqueda

    var body: some View {
        GeometryReader { geometria in
            if let d = coordinador.deteccion, let consulta = coordinador.consulta {
                let imagen = coordinador.tamanoImagen
                let esquina = AspectFill.aVista(x: d.x, y: d.y, anchoImagen: imagen.width, altoImagen: imagen.height,
                                                anchoVista: geometria.size.width, altoVista: geometria.size.height)
                let opuesta = AspectFill.aVista(x: d.x + d.ancho, y: d.y + d.alto, anchoImagen: imagen.width,
                                                altoImagen: imagen.height, anchoVista: geometria.size.width,
                                                altoVista: geometria.size.height)
                let etiqueta = String(format: "%@ %.2f", consulta.nombre, d.puntuacion)
                    + (d.distancia.map { String(format: " · %.2f m", $0) } ?? "")
                Rectangle()
                    .stroke(Color.green, lineWidth: 4)
                    .frame(width: opuesta.x - esquina.x, height: opuesta.y - esquina.y)
                    .overlay(alignment: .topLeading) {
                        Text(etiqueta).font(.caption.bold()).padding(4)
                            .background(Color.green).foregroundStyle(.black).offset(y: -24)
                    }
                    .position(x: (esquina.x + opuesta.x) / 2, y: (esquina.y + opuesta.y) / 2)
            }
            // Ancla 3D proyectada (D08): debe quedarse sobre el objeto al mover el móvil.
            if let p = coordinador.ancla?.proyeccion {
                let imagen = coordinador.tamanoImagen
                let punto = AspectFill.aVista(x: p.x, y: p.y, anchoImagen: imagen.width, altoImagen: imagen.height,
                                              anchoVista: geometria.size.width, altoVista: geometria.size.height)
                Circle()
                    .stroke(Color.orange, lineWidth: 3)
                    .background(Circle().fill(Color.orange.opacity(0.35)))
                    .frame(width: 22, height: 22)
                    .position(x: punto.x, y: punto.y)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension CoordinadorDeBusqueda {
    /// El registro de métricas de la app, para mostrar su estado y su interruptor.
    var metricasLocales: RegistroDeMetricasLocal? { metricas as? RegistroDeMetricasLocal }

    /// Nombre del modelo compilado y del diccionario dentro del paquete de la app (los genera modelos/).
    static let recursoModelo = "DetectorYOLOE26L"
    static let recursoDiccionario = "consultas"
    static let recursoCodificador = "CodificadorMobileCLIP2B"
    /// Carpeta con el modelo de visión y lenguaje (pesos MLX + tokenizador; modelos/vlm/preparar_vlm_app.py).
    static let recursoVLM = "VLM"

    /// Ruta lenta (D14): nil si la app se compiló sin el modelo.
    static func verificadorDelPaqueteDeLaApp() -> VerificadorVisual? {
        guard let carpeta = Bundle.main.url(forResource: recursoVLM, withExtension: nil),
              FileManager.default.fileExists(atPath: carpeta.appendingPathComponent("config.json").path) else { return nil }
        let nombre = (try? String(contentsOf: carpeta.appendingPathComponent("nombre.txt"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return VerificadorMLX(carpeta: carpeta, nombre: nombre)
    }

    /// Carga el detector y el diccionario del paquete de la app; si falta alguno, la app sigue
    /// funcionando con el aviso de obstáculos y avisa en pantalla.
    @MainActor
    static func desdeElPaqueteDeLaApp() -> CoordinadorDeBusqueda {
        let detector: DetectorDeObjetos = Bundle.main.url(forResource: recursoModelo, withExtension: "mlmodelc")
            .flatMap { try? DetectorYOLOE(url: $0) } ?? DetectorNoDisponible()
        let diccionario = Bundle.main.url(forResource: recursoDiccionario, withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? DiccionarioDeConsultas(json: $0) }
        let codificador = Bundle.main.url(forResource: recursoCodificador, withExtension: "mlmodelc")
        return CoordinadorDeBusqueda(detector: detector, diccionario: diccionario, urlCodificador: codificador,
                                     metricas: RegistroDeMetricasLocal.deLaApp())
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
