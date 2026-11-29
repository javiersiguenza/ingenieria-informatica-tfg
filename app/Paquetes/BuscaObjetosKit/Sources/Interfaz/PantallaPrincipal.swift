// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Pantalla principal para uso sin vista (D18; guía en app/GUIA_INTERACCION.md). Toda la pantalla es
// una zona táctil con gestos fijos, iguales con y sin VoiceOver: doble toque para hablar, un toque
// para saber dónde está el objeto, mantener pulsado cuando se tiene, deslizar hacia abajo para
// cancelar, hacia arriba para «¿es esto?», a la izquierda para «¿qué hay?» y a la derecha para la
// ayuda. Encima solo hay dos cosas: el estado en letra grande (para quien ve poco) y el botón de
// ajustes. El panel de diagnóstico de las tareas anteriores vive en el modo de pruebas.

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
    @State private var ajustes: AjustesDeLaApp
    @State private var cuenta: GestorDeCuenta
    @State private var vocabulario: GestorDeVocabulario
    @State private var mostrandoAjustes = false
    @Environment(\.scenePhase) private var fase

    public init() {
        let coordinador = CoordinadorDeBusqueda.desdeElPaqueteDeLaApp()
        _coordinador = State(initialValue: coordinador)
        let voz = ControladorDeVoz(coordinador: coordinador)
        let rutaLenta = ControladorDeRutaLenta(coordinador: coordinador,
                                               verificador: CoordinadorDeBusqueda.verificadorDelPaqueteDeLaApp())
        voz.rutaLenta = rutaLenta
        // Comprobación automática al localizar (2026-11-19): solo si la app lleva el modelo.
        if rutaLenta.disponible {
            coordinador.alNecesitarComprobacion = { [weak rutaLenta] punto in rutaLenta?.comprobarAutomaticamente(punto: punto) }
        }
        _voz = State(initialValue: voz)
        _rutaLenta = State(initialValue: rutaLenta)
        let ajustes = AjustesDeLaApp()
        let cuenta = GestorDeCuenta.deLaApp()
        ajustes.conectar(coordinador: coordinador, cuenta: cuenta)
        _ajustes = State(initialValue: ajustes)
        _cuenta = State(initialValue: cuenta)
        let vocabulario = GestorDeVocabulario.deLaApp(cuenta: cuenta)
        voz.vocabulario = vocabulario
        _vocabulario = State(initialValue: vocabulario)
    }

    /// La app no se usa sin haber pasado la bienvenida y con la sesión iniciada
    /// (2026-11-19). Sin servidor configurado (hasta S06) basta con la bienvenida.
    private var necesitaBienvenida: Bool {
        !ajustes.bienvenidaCompletada || cuenta.estado == .sinCuenta
    }

    public var body: some View {
        Group {
            if necesitaBienvenida {
                Bienvenida(coordinador: coordinador, cuenta: cuenta, ajustes: ajustes, rutaLentaDisponible: rutaLenta.disponible)
            } else {
                pantallaDeBusqueda
            }
        }
        // Azul de acento con contraste ≥ 4,5:1 (el del sistema se queda en ~3,6:1; D11).
        .tint(Estilo.acento)
    }

    private var pantallaDeBusqueda: some View {
        ZStack {
            VistaAR(coordinador: coordinador)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            ZonaTactil(valor: coordinador.fraseDeEstado) { gesto in ejecutar(gesto) }
                .ignoresSafeArea()
                .accessibilitySortPriority(2)
            if ajustes.modoDePruebas {
                PanelDePruebas(coordinador: coordinador, voz: voz, rutaLenta: rutaLenta)
            } else {
                EstadoVisible(coordinador: coordinador, escuchando: voz.escuchando, transcripcion: voz.transcripcion)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)  // VoiceOver lo lee como valor de la zona táctil
            }
            VStack {
                HStack {
                    Spacer()
                    Button { mostrandoAjustes = true } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.title2)
                            .frame(width: 56, height: 56)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .accessibilityLabel("Ajustes")
                    .accessibilityHint("Voz, vibración, cuenta y privacidad")
                    .accessibilitySortPriority(1)
                    .padding(.trailing, 12)
                }
                Spacer()
            }
        }
        .sheet(isPresented: $mostrandoAjustes) {
            PantallaAjustes(ajustes: ajustes, cuenta: cuenta, vocabulario: vocabulario, coordinador: coordinador,
                            rutaLentaDisponible: rutaLenta.disponible) { coordinador.decir($0) }
        }
        // Con VoiceOver fuera de la zona de uso directo, el Magic Tap del sistema hace lo mismo.
        .accessibilityAction(.magicTap) { ejecutar(.magicTap) }
        .onAppear {
            // La cámara y el aviso de obstáculos trabajan todo el tiempo: la pantalla no se apaga
            // sola (con la cortina de pantalla sigue «encendida» aunque se vea negra).
            UIApplication.shared.isIdleTimerDisabled = true
        }
        // Al volver a primer plano se envían las métricas pendientes, si el envío está activado (D12).
        .onChange(of: fase) { _, nueva in
            if nueva == .active { coordinador.volverAPrimerPlano() }
            if nueva == .background { coordinador.pasarASegundoPlano() }
            // Baja lo guardado en otro teléfono y sube lo que quedó pendiente sin conexión (RF-19).
            if nueva == .active { Task { await vocabulario.sincronizar() } }
            if nueva == .active { coordinador.metricasLocales?.enviarPendientes() }
            // El modelo de la ruta lenta ocupa cientos de MB: fuera de primer plano se suelta (D14).
            if nueva == .background { rutaLenta.liberar() }
        }
        // Medición de la ruta lenta en el iPhone sin intervención (D14): -MedirRutaLenta 10
        .task { await vocabulario.sincronizar() }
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

    private var contexto: ContextoDeInteraccion {
        ContextoDeInteraccion(hayBusqueda: coordinador.estado != .reposo, preguntaPendiente: coordinador.preguntaPendiente,
                              escuchando: voz.escuchando, rutaLentaDisponible: rutaLenta.disponible,
                              rutaLentaOcupada: rutaLenta.ocupado, puedeRetomar: coordinador.puedeRetomar)
    }

    private func ejecutar(_ gesto: GestoSinVista) {
        switch InteraccionSinVista.accion(para: gesto, en: contexto) {
        case .decirEstado: coordinador.decirEstado()
        case .hablar, .dejarDeEscuchar: voz.alternar()
        case .confirmar: coordinador.confirmarEncontrado()
        case .rechazar: coordinador.rechazarObjetoActual()
        case .cancelar:
            coordinador.cancelar()
            coordinador.decir("Búsqueda cancelada")
        case .verificar: rutaLenta.verificar()
        case .describir: rutaLenta.describir()
        case .ayuda: coordinador.decir(InteraccionSinVista.ayuda(rutaLentaDisponible: rutaLenta.disponible, voiceOver: UIAccessibility.isVoiceOverRunning))
        case .explicar(let texto): coordinador.decir(texto)
        case .ignorar: break
        }
    }
}

/// Estado en letra grande y alto contraste para quien conserva algo de visión. Solo visual.
struct EstadoVisible: View {
    let coordinador: CoordinadorDeBusqueda
    let escuchando: Bool
    let transcripcion: String?

    var body: some View {
        VStack {
            Text(titulo)
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .padding()
                .frame(maxWidth: .infinity)
                .background(color.opacity(0.85), in: RoundedRectangle(cornerRadius: 20))
                .padding(.horizontal, 12)
                .padding(.top, 72)
            Spacer()
            Text(escuchando ? (transcripcion ?? "Te escucho…") : "Toca dos veces para hablar")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .padding()
                .frame(maxWidth: .infinity)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 12)
                .padding(.bottom, 24)
        }
    }

    private var titulo: String {
        let nombre = coordinador.consulta?.nombre ?? ""
        switch coordinador.estado {
        case .reposo:
            switch coordinador.obstaculo.nivel {
            case .peligro where coordinador.peligroReal: return "¡Obstáculo cerca!"
            case .peligro: return "Precaución"
            case .precaucion: return "Precaución"
            default: return "Sin búsqueda"
            }
        case .encontrado: return "¿Tienes \(nombre)?"
        case .verificando: return "Comprobando…"
        case .guiando, .inspeccion, .fueraDeEncuadre:
            // Lo que se recuerda no se presenta como lo que se ve (2026-11-19).
            if let hace = coordinador.vistoHace, let ancla = coordinador.ancla {
                return "No lo veo · lo vi hace \(max(1, Int(hace.rounded()))) s\n\(ancla.direccion.hablada) · "
                    + Formatos.distanciaHablada(ancla.distancia)
            }
            let d = coordinador.deteccion?.distancia ?? coordinador.ancla?.distancia
            return nombre + (d.map { " · " + Formatos.distanciaHablada($0) } ?? "")
        default: return "Buscando \(nombre)"
        }
    }

    /// Fondos oscuros: el texto blanco mantiene un contraste ≥ 4,5:1 (WCAG 2.2, 1.4.3).
    private var color: Color {
        // Rojo solo si el árbitro lo trata como peligro (no la mesa donde está apoyado el objeto).
        if coordinador.peligroReal { return Color(red: 0.70, green: 0.0, blue: 0.0) }
        switch coordinador.estado {
        case .encontrado: return Color(red: 0.62, green: 0.28, blue: 0.0)
        case .guiando, .inspeccion, .fueraDeEncuadre:
            // Verde solo cuando se ve; gris oscuro cuando se guía con lo que se recuerda.
            return coordinador.vistoHace == nil ? Color(red: 0.0, green: 0.42, blue: 0.16) : Color(white: 0.25)
        case .reposo: return .black
        default: return Color(red: 0.0, green: 0.25, blue: 0.62)
        }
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