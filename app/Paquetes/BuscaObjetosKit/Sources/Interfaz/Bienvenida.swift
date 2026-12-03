// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Bienvenida por pasos (2026-11-19; rediseño visual de Rastro el
// 2026-12-02): qué hace la app, cómo se usa (con práctica del gesto principal), permisos, cuenta
// (obligatoria) y consejos para empezar. Pensada para usarse sin vista (app/GUIA_INTERACCION.md §5):
//  - Un paso por pantalla y título como encabezado; al cambiar de paso VoiceOver se coloca en el
//    título («Paso n de 5. …»). Sin VoiceOver, la app lee el paso en voz alta.
//  - Botón principal grande y siempre abajo, a todo el ancho; «Atrás» arriba. Nada de deslizar entre
//    pasos (chocaría con los gestos de VoiceOver).
//  - Las ilustraciones y la barra de progreso son solo visuales: VoiceOver no las lee y con letra de
//    accesibilidad se ocultan para dejar sitio al texto. Con «Reducir movimiento» no se animan.
//  - Cada idea es una fila con icono: VoiceOver la lee de una vez y avanza de fila en fila.
//  - Los permisos se explican antes de que salga el diálogo del sistema y el resultado se dice.
//  - El paso de la cuenta no deja continuar sin sesión, salvo en versiones sin servidor configurado.

import AVFoundation
import Datos
import Nucleo
import Speech
import SwiftUI

struct Bienvenida: View {
    enum Paso: Int, CaseIterable {
        case presentacion, uso, permisos, cuenta, listo
    }

    let coordinador: CoordinadorDeBusqueda
    let cuenta: GestorDeCuenta
    let ajustes: AjustesDeLaApp
    let rutaLentaDisponible: Bool

    @State private var paso: Paso
    @State private var practicado = false
    @State private var permisos: String?
    @State private var concedidos: [Bool]?
    @State private var pidiendoPermisos = false
    @AccessibilityFocusState private var foco: Foco?
    @Environment(\.dynamicTypeSize) private var tamanoDeLetra
    @Environment(\.accessibilityReduceMotion) private var sinMovimiento

    enum Foco: Hashable { case titulo, continuar }

    init(coordinador: CoordinadorDeBusqueda, cuenta: GestorDeCuenta, ajustes: AjustesDeLaApp, rutaLentaDisponible: Bool) {
        self.coordinador = coordinador
        self.cuenta = cuenta
        self.ajustes = ajustes
        self.rutaLentaDisponible = rutaLentaDisponible
        // Siempre desde el principio (2026-12-03): sin sesión se repite
        // entera, también al abrir la app días después de cerrar sesión.
        _paso = State(initialValue: .presentacion)
    }

    private var voiceOver: Bool { UIAccessibility.isVoiceOverRunning }
    /// Con letra de accesibilidad las ilustraciones se quitan: el texto necesita la pantalla.
    private var conIlustraciones: Bool { !tamanoDeLetra.isAccessibilitySize }

    var body: some View {
        VStack(spacing: 0) {
            cabecera
            contenido
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .id(paso)
                // Solo se anima la entrada: el paso que sale se quita al momento. Con una salida
                // animada, si el estado cambiaba durante la transición (al iniciar sesión, por
                // ejemplo) el paso saliente se quedaba invisible en la jerarquía y la auditoría de
                // accesibilidad lo encontraba en pantallas posteriores (2026-12-03).
                .transition(.asymmetric(
                    insertion: sinMovimiento ? .opacity : .opacity.combined(with: .offset(y: 16)),
                    removal: .identity))
            // Sin sesión, la única acción del paso es la del formulario («Iniciar sesión» o «Crear
            // cuenta»): un segundo botón desactivado solo confundiría. Aparece al entrar.
            if !(paso == .cuenta && cuenta.estado == .sinCuenta) { botonPrincipal }
        }
        .background(fondo)
        .foregroundStyle(Estilo.texto)
        .animation(.easeOut(duration: 0.3), value: paso)
        .onAppear {
            // Si llega marcada como completada (sesión cerrada en un arranque anterior o rechazada por
            // el servidor), se desmarca: «Empezar» solo la vuelve a marcar al final. PantallaPrincipal
            // recrea la vista al cambiar la marca, así que la firma suena una sola vez.
            if ajustes.bienvenidaCompletada {
                ajustes.bienvenidaCompletada = false
                return
            }
            if paso == .presentacion { FirmaHaptica.reproducir() }
            presentar()
        }
        .onChange(of: paso) { presentar() }
        .onChange(of: cuenta.conectada) { _, conectada in
            guard conectada, paso == .cuenta else { return }
            if !voiceOver { coordinador.decir("Sesión iniciada. Toca el botón Continuar, abajo.") }
            foco = .continuar
        }
    }

    /// Tinta con un halo ámbar muy tenue arriba: da profundidad sin restar contraste al texto
    /// (el halo no pasa del 10 % de opacidad y el texto se mide sobre el tono más claro).
    private var fondo: some View {
        ZStack {
            Estilo.fondo
            RadialGradient(colors: [Estilo.ambar.opacity(0.10), .clear], center: .top, startRadius: 0, endRadius: 420)
        }
        .ignoresSafeArea()
    }

    // MARK: - Partes fijas

    private var cabecera: some View {
        HStack(spacing: 16) {
            if paso != .presentacion {
                Button { retroceder() } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(EstiloBotonRedondo())
                .accessibilityLabel("Atrás")
            } else {
                Color.clear.frame(width: 56, height: 56).accessibilityHidden(true)
            }
            // Progreso: cinco segmentos, los hechos en ámbar. VoiceOver ya dice «Paso n de 5» en el título.
            HStack(spacing: 6) {
                ForEach(Paso.allCases, id: \.rawValue) { p in
                    Capsule()
                        .fill(p.rawValue <= paso.rawValue ? Estilo.ambar : Estilo.borde)
                        .frame(height: 6)
                }
            }
            .accessibilityHidden(true)
            Color.clear.frame(width: 56, height: 1).accessibilityHidden(true)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private func encabezado(subtitulo: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(titulo)
                .font(.largeTitle.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityLabel("Paso \(paso.rawValue + 1) de \(Paso.allCases.count). \(titulo)")
                .accessibilityFocused($foco, equals: .titulo)
            if let subtitulo {
                Text(subtitulo)
                    .font(.title3)
                    .foregroundStyle(Estilo.textoSecundario)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var botonPrincipal: some View {
        Button { avanzar() } label: {
            HStack(spacing: 10) {
                Text(textoDelBoton)
                if sePuedeAvanzar && !tamanoDeLetra.isAccessibilitySize {
                    Image(systemName: paso == .listo ? "location.north.fill" : "arrow.right")
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(EstiloBotonPrincipal())
        .disabled(!sePuedeAvanzar)
        .accessibilityHint(sePuedeAvanzar ? "" : pistaBloqueado)
        .accessibilityFocused($foco, equals: .continuar)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }

    // MARK: - Contenido de cada paso

    @ViewBuilder private var contenido: some View {
        switch paso {
        case .presentacion:
            pagina {
                if conIlustraciones {
                    ZStack {
                        AnillosDePulso(periodo: 3.2, anillos: 4).frame(width: 260, height: 260)
                        RoundedRectangle(cornerRadius: 40)
                            .fill(LinearGradient(colors: [Color(red: 0.11, green: 0.15, blue: 0.29), Estilo.fondo],
                                                 startPoint: .topTrailing, endPoint: .bottomLeading))
                            .frame(width: 150, height: 150)
                            .overlay(RoundedRectangle(cornerRadius: 40).strokeBorder(Estilo.borde, lineWidth: 1))
                        LogoRastro(animado: true).frame(width: 118, height: 118)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 220)
                }
                encabezado(subtitulo: Self.entradilla)
                Filas(Self.ideasPresentacion)
            }
        case .uso:
            // A la vista, la práctica va justo bajo el título (es lo importante del paso); VoiceOver
            // lee primero las instrucciones y después llega a la zona (prioridades de lectura).
            pagina {
                encabezado().accessibilitySortPriority(3)
                zonaDePractica.accessibilitySortPriority(1)
                Filas(ideasUso).accessibilitySortPriority(2)
            }
            .accessibilityElement(children: .contain)
        case .permisos:
            pagina {
                if conIlustraciones {
                    Ilustracion(simbolo: "hand.raised.fill")
                }
                encabezado(subtitulo: "Rastro necesita tres permisos. Al tocar Dar permisos, iOS te preguntará tres veces: elige Permitir en cada una.")
                Filas(Self.ideasPermisos.enumerated().map { i, idea in
                    var fila = idea
                    if let concedidos { fila.estado = concedidos[i] }
                    return fila
                })
                if let permisos {
                    Text(permisos)
                        .font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        case .cuenta:
            pasoCuenta
        case .listo:
            pagina {
                if conIlustraciones {
                    Ilustracion(simbolo: "iphone.gen3.radiowaves.left.and.right")
                }
                encabezado()
                Filas(ideasListo)
            }
        }
    }

    /// Página desplazable con márgenes cómodos: con letra grande nada se corta (D11).
    private func pagina<C: View>(@ViewBuilder _ contenido: () -> C) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) { contenido() }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
    }

    private var zonaDePractica: some View {
        // La zona de práctica conserva una altura mínima cómoda para el dedo.
        ZonaTactil(valor: practicado ? "Práctica hecha" : "Sin practicar", etiqueta: "Zona de práctica",
                   enfocarAlAparecer: false) { practicar($0) }
            .background {
                RoundedRectangle(cornerRadius: 28)
                    .fill(Estilo.elevada)
                    .overlay {
                        AnillosDePulso(color: practicado ? Estilo.menta : Estilo.ambar, activo: !practicado, periodo: 1.8)
                            .padding(24)
                    }
                    .overlay(RoundedRectangle(cornerRadius: 28)
                        .strokeBorder(practicado ? Estilo.menta : Estilo.ambar, lineWidth: 2))
            }
            .overlay {
                VStack(spacing: 12) {
                    Image(systemName: practicado ? "checkmark.circle.fill" : "hand.tap.fill")
                        .font(.system(size: 52, weight: .semibold))
                        .foregroundStyle(practicado ? Estilo.menta : Estilo.ambar)
                        .symbolEffect(.bounce, value: practicado)
                    Text(practicado ? "¡Bien hecho!" : "Toca dos veces aquí")
                        .font(.title2.weight(.bold))
                        .multilineTextAlignment(.center)
                }
                .padding()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .frame(minHeight: 230)
    }

    @ViewBuilder private var pasoCuenta: some View {
        switch cuenta.estado {
        case .conectada(let email):
            pagina {
                if conIlustraciones { Ilustracion(simbolo: "person.crop.circle.badge.checkmark", color: Estilo.menta) }
                encabezado(subtitulo: "Sesión iniciada como \(email). Toca Continuar.")
            }
        case .sinPlataforma:
            pagina {
                encabezado(subtitulo: "Esta versión de la app todavía no tiene servidor, así que no se puede crear la cuenta. De momento puedes continuar sin ella; cuando el servidor esté disponible, la app te la pedirá.")
            }
        case .sinCuenta:
            // El título del paso va dentro del formulario y se desplaza con él, igual que el aviso:
            // con letra de accesibilidad, fuera del desplazamiento empujaba los campos fuera de la
            // pantalla y no se podía crear la cuenta, que es obligatoria (hallazgo de la auditoría D11).
            FormularioDeAcceso(cuenta: cuenta, obligatoria: true,
                               aviso: voiceOver ? nil : "Para escribir el correo y la contraseña sin ver la pantalla, activa VoiceOver: di a Siri «Activa VoiceOver», o pide ayuda a otra persona solo para este paso.") {
                encabezado(subtitulo: "Para usar Rastro necesitas una cuenta. Guarda tus preferencias de voz, sonido y vibración y los objetos a los que pongas nombre.")
            }
        }
    }

    // MARK: - Textos

    private var titulo: String {
        switch paso {
        case .presentacion: return "Esto es Rastro"
        case .uso: return "Cómo se usa"
        case .permisos: return "Permisos"
        case .cuenta: return "Tu cuenta"
        case .listo: return "Todo listo"
        }
    }

    static let entradilla = "Te ayuda a encontrar tus cosas de casa: las gafas, las llaves, el mando de la tele."

    static let ideasPresentacion: [Idea] = [
        Idea("mic.fill", "Dices qué buscas, con tus palabras."),
        Idea("dot.radiowaves.left.and.right", "Mueves el móvil despacio y te guía con vibraciones, sonidos y voz."),
        Idea("exclamationmark.triangle.fill", "Te avisa si hay un obstáculo cerca."),
        Idea("lock.shield.fill", "Todo pasa en tu iPhone: las imágenes y tu voz no salen del teléfono."),
    ]

    private var ideasUso: [Idea] {
        if voiceOver {
            return [
                Idea("hand.tap.fill", "En la pantalla de búsqueda, toca dos veces y di qué buscas. El Magic Tap, doble toque con dos dedos, hace lo mismo desde cualquier sitio."),
                Idea("questionmark.bubble.fill", "Cuando te pregunte si lo tienes, toca dos veces y responde: sí, todavía no, o no es esto."),
                Idea("dial.medium.fill", "El resto de órdenes están en el rotor de acciones, deslizando hacia arriba o hacia abajo."),
                Idea("hand.tap.fill", "Prueba ahora en la zona de práctica, a continuación."),
            ]
        }
        return [
            Idea("hand.tap.fill", "Toda la pantalla responde a gestos, sin buscar botones. Toca dos veces para hablar."),
            Idea("location.fill", "Un toque te dice dónde está el objeto."),
            Idea("hand.raised.fill", "Mantén pulsado cuando lo tengas."),
            Idea("arrow.down.circle.fill", "Desliza hacia abajo para cancelar."),
            Idea("questionmark.bubble.fill", "Cuando te pregunte si lo tienes, toca dos veces y responde: sí, todavía no, o no es esto."),
        ]
    }

    static let ideasPermisos: [Idea] = [
        Idea("camera.fill", "La cámara, para ver los objetos y medir distancias."),
        Idea("mic.fill", "El micrófono, para oír qué buscas."),
        Idea("waveform", "El reconocimiento de voz, para entender la frase dentro del iPhone."),
    ]

    private var ideasListo: [Idea] {
        let gestos = voiceOver ? "Toca dos veces la zona de búsqueda o haz Magic Tap" : "Toca dos veces la pantalla"
        return [
            Idea("iphone", "Sujeta el móvil delante de ti, a la altura del pecho, con la pantalla hacia ti y la cámara hacia delante."),
            Idea("mic.fill", "\(gestos) y di qué buscas."),
            Idea("dot.radiowaves.forward", "Gira despacio: cuanto más cerca estés, más rápida será la vibración."),
            Idea("exclamationmark.triangle.fill", "Una vibración grave y sostenida avisa de un obstáculo."),
            Idea("gearshape.fill", "La ayuda está siempre en Ajustes."),
        ]
    }

    private static func juntar(_ ideas: [Idea]) -> String { ideas.map(\.texto).joined(separator: " ") }

    private var textoDelBoton: String {
        switch paso {
        case .permisos where permisos == nil: return pidiendoPermisos ? "Un momento…" : "Dar permisos"
        case .listo: return "Empezar"
        default: return "Continuar"
        }
    }

    private var sePuedeAvanzar: Bool {
        switch paso {
        case .cuenta: return cuenta.estado != .sinCuenta
        case .permisos: return !pidiendoPermisos
        default: return true
        }
    }

    private var pistaBloqueado: String {
        paso == .cuenta ? "Primero inicia sesión o crea una cuenta, arriba." : "Espera un momento."
    }

    /// Lo que se lee en voz alta sin VoiceOver al llegar al paso.
    private var textoHablado: String {
        let cabecera = "Paso \(paso.rawValue + 1) de \(Paso.allCases.count). \(titulo). "
        switch paso {
        case .presentacion:
            return cabecera + Self.entradilla + " " + Self.juntar(Self.ideasPresentacion) + " Toca el botón Continuar, en la parte de abajo de la pantalla."
        case .uso: return cabecera + Self.juntar(ideasUso) + " Prueba ahora: toca dos veces en el centro de la pantalla."
        case .permisos:
            return cabecera + "La app necesita tres permisos. " + Self.juntar(Self.ideasPermisos) + " Al tocar Dar permisos, iOS te preguntará tres veces. Elige Permitir en cada una. El botón está abajo."
        case .cuenta:
            switch cuenta.estado {
            case .conectada: return cabecera + "Ya tienes la sesión iniciada. Toca Continuar, abajo."
            case .sinPlataforma: return cabecera + "Esta versión aún no tiene servidor. Toca Continuar, abajo."
            case .sinCuenta: return cabecera + "Necesitas una cuenta. Para escribir sin ver la pantalla, activa VoiceOver diciendo a Siri: activa VoiceOver."
            }
        case .listo: return cabecera + Self.juntar(ideasListo) + " Toca Empezar, abajo."
        }
    }

    // MARK: - Acciones

    private func presentar() {
        if voiceOver {
            // VoiceOver lee el título al colocarse en él; la app no habla por encima.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { foco = .titulo }
        } else {
            coordinador.decir(textoHablado)
        }
    }

    private func avanzar() {
        switch paso {
        case .permisos where permisos == nil:
            Task { await pedirPermisos() }
        case .listo:
            FirmaHaptica.reproducir()
            ajustes.bienvenidaCompletada = true
            coordinador.decir(voiceOver ? "Listo. Toca dos veces la zona de búsqueda y di qué buscas."
                                        : "Listo. Toca dos veces la pantalla y di qué buscas.")
        default:
            if let siguiente = Paso(rawValue: paso.rawValue + 1) { paso = siguiente }
        }
    }

    private func retroceder() {
        if let anterior = Paso(rawValue: paso.rawValue - 1) { paso = anterior }
    }

    private func practicar(_ gesto: GestoSinVista) {
        let frase: String
        switch gesto {
        case .dobleToque, .magicTap:
            practicado = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            frase = "¡Muy bien! Así pedirás un objeto: después del tono, di por ejemplo: dónde están mis gafas. Ahora toca Continuar, abajo."
        case .toque: frase = "Eso ha sido un toque: en la búsqueda te dice dónde está el objeto. Para hablar, toca dos veces seguidas."
        case .mantener: frase = "Eso ha sido mantener pulsado: lo usarás cuando tengas el objeto en la mano."
        case .deslizarAbajo: frase = "Deslizar hacia abajo cancela la búsqueda."
        case .deslizarArriba: frase = "Deslizar hacia arriba comprueba si lo que tienes delante es lo que buscas."
        case .deslizarIzquierda: frase = "Deslizar a la izquierda describe lo que hay delante."
        case .deslizarDerecha: frase = "Deslizar a la derecha repite la ayuda."
        case .noEsEsto: frase = "No es esto descarta lo que tienes delante y sigue buscando en otro sitio."
        }
        coordinador.decir(frase)
    }

    private func pedirPermisos() async {
        pidiendoPermisos = true
        defer { pidiendoPermisos = false }
        let camara = await AVCaptureDevice.requestAccess(for: .video)
        let microfono = await AVAudioApplication.requestRecordPermission()
        let voz = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        concedidos = [camara, microfono, voz]
        let faltan = [camara ? nil : "la cámara", microfono ? nil : "el micrófono", voz ? nil : "el reconocimiento de voz"]
            .compactMap { $0 }
        let texto = faltan.isEmpty
            ? "Permisos concedidos. Toca Continuar."
            : "Falta permiso para \(faltan.joined(separator: ", ")). Sin él la app no podrá \(camara ? "entenderte" : "ver los objetos"). Puedes darlo después en la app Ajustes del iPhone, en Rastro. Toca Continuar."
        permisos = texto
        coordinador.decir(texto)
        foco = .continuar
    }
}

/// Una idea de la bienvenida: icono decorativo y frase. `estado` marca un permiso concedido o no.
struct Idea {
    let simbolo: String
    let texto: String
    var estado: Bool?

    init(_ simbolo: String, _ texto: String) {
        self.simbolo = simbolo
        self.texto = texto
    }
}

/// Lista de ideas con icono. Cada fila es un elemento de VoiceOver (se lee la frase; el icono no) y
/// el estado del permiso se dice con palabras, no solo con el color.
private struct Filas: View {
    let ideas: [Idea]
    @Environment(\.dynamicTypeSize) private var tamanoDeLetra

    init(_ ideas: [Idea]) { self.ideas = ideas }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(ideas.enumerated()), id: \.offset) { _, idea in
                HStack(alignment: .top, spacing: 16) {
                    if !tamanoDeLetra.isAccessibilitySize {
                        Image(systemName: idea.simbolo)
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(Estilo.ambar)
                            .frame(width: 52, height: 52)
                            .background(Estilo.ambar.opacity(0.14), in: RoundedRectangle(cornerRadius: 16))
                    }
                    Text(idea.texto)
                        .font(.title3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, tamanoDeLetra.isAccessibilitySize ? 0 : 12)
                    if let estado = idea.estado {
                        Image(systemName: estado ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(estado ? Estilo.menta : Estilo.coral)
                            .padding(.top, 12)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(idea.estado.map { idea.texto + ($0 ? " Concedido." : " No concedido.") } ?? idea.texto)
            }
        }
    }
}

/// Símbolo grande dentro de anillos: cabecera visual de un paso. Solo decorativa.
private struct Ilustracion: View {
    let simbolo: String
    var color: Color = Estilo.ambar

    var body: some View {
        ZStack {
            AnillosDePulso(color: color, periodo: 3.2).frame(width: 200, height: 200)
            Circle().fill(Estilo.elevada).frame(width: 104, height: 104)
                .overlay(Circle().strokeBorder(color, lineWidth: 2))
            Image(systemName: simbolo)
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 180)
        .accessibilityHidden(true)
    }
}
