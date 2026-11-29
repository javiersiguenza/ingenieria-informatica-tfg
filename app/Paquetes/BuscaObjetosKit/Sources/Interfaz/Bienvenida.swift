// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Bienvenida por pasos (2026-11-19): qué hace la app, cómo se usa (con
// práctica del gesto principal), permisos, cuenta (obligatoria) y consejos para empezar. Pensada para
// usarse sin vista (app/GUIA_INTERACCION.md §5):
//  - Un paso por pantalla, «Paso n de 5» y título como encabezado; al cambiar de paso VoiceOver se
//    coloca en el título. Sin VoiceOver, la app lee el paso en voz alta.
//  - Botón principal grande y siempre abajo, a todo el ancho; «Atrás» arriba. Nada de deslizar entre
//    pasos (chocaría con los gestos de VoiceOver).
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
    @State private var pidiendoPermisos = false
    @AccessibilityFocusState private var foco: Foco?
    @Environment(\.dynamicTypeSize) private var tamanoDeLetra

    enum Foco: Hashable { case titulo, continuar }

    init(coordinador: CoordinadorDeBusqueda, cuenta: GestorDeCuenta, ajustes: AjustesDeLaApp, rutaLentaDisponible: Bool) {
        self.coordinador = coordinador
        self.cuenta = cuenta
        self.ajustes = ajustes
        self.rutaLentaDisponible = rutaLentaDisponible
        // Si ya se completó y solo falta la sesión (se cerró o se borró la cuenta), directo a la cuenta.
        _paso = State(initialValue: ajustes.bienvenidaCompletada ? .cuenta : .presentacion)
    }

    private var voiceOver: Bool { UIAccessibility.isVoiceOverRunning }

    var body: some View {
        VStack(spacing: 0) {
            cabecera
            contenido
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // Sin sesión, la única acción del paso es la del formulario («Iniciar sesión» o «Crear
            // cuenta»): un segundo botón desactivado solo confundiría. Aparece al entrar.
            if !(paso == .cuenta && cuenta.estado == .sinCuenta) { botonPrincipal }
        }
        .background(Color(.systemGroupedBackground))
        .onAppear { presentar() }
        .onChange(of: paso) { presentar() }
        .onChange(of: cuenta.conectada) { _, conectada in
            guard conectada, paso == .cuenta else { return }
            if !voiceOver { coordinador.decir("Sesión iniciada. Toca el botón Continuar, abajo.") }
            foco = .continuar
        }
    }

    // MARK: - Partes fijas

    private var cabecera: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Con letra de accesibilidad, «Atrás» y «Paso n de 5» no caben en una línea (D11).
            let fila = tamanoDeLetra.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
            fila {
                if paso != .presentacion && !(ajustes.bienvenidaCompletada && paso == .cuenta) {
                    Button { retroceder() } label: {
                        Label("Atrás", systemImage: "chevron.left").font(.title3)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                }
                if !tamanoDeLetra.isAccessibilitySize { Spacer() }
                // VoiceOver ya lo lee como parte del título: oculto para no oírlo dos veces (D11).
                Text("Paso \(paso.rawValue + 1) de \(Paso.allCases.count)")
                    .font(.headline)
                    .textoDeApoyo()
                    .accessibilityHidden(true)
            }
            Text(titulo)
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityLabel("Paso \(paso.rawValue + 1) de \(Paso.allCases.count). \(titulo)")
                .accessibilityFocused($foco, equals: .titulo)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var botonPrincipal: some View {
        Button { avanzar() } label: {
            Text(textoDelBoton)
                .font(.title2.bold())
                .foregroundStyle(Estilo.textoSobreAcento)
                .frame(maxWidth: .infinity, minHeight: 72)
        }
        .buttonStyle(.borderedProminent)
        .disabled(!sePuedeAvanzar)
        .accessibilityHint(sePuedeAvanzar ? "" : pistaBloqueado)
        .accessibilityFocused($foco, equals: .continuar)
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
    }

    // MARK: - Contenido de cada paso

    @ViewBuilder private var contenido: some View {
        switch paso {
        case .presentacion:
            ScrollView {
                Texto(Self.textoPresentacion)
            }
        case .uso:
            // Desplazable: con letra grande el texto no cabe y se cortaba con «…» (D11). La zona de
            // práctica conserva una altura mínima cómoda para el dedo.
            ScrollView {
                Texto(textoUso)
                ZonaTactil(valor: practicado ? "Práctica hecha" : "Sin practicar", etiqueta: "Zona de práctica",
                           enfocarAlAparecer: false) { practicar($0) }
                    .background(RoundedRectangle(cornerRadius: 24).fill(Color.accentColor.opacity(practicado ? 0.35 : 0.15)))
                    .overlay {
                        Text(practicado ? "¡Bien!" : "Zona de práctica:\ntoca dos veces aquí")
                            .font(.title2.bold())
                            .multilineTextAlignment(.center)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 260)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
            }
        case .permisos:
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Texto(Self.textoPermisos)
                    if let permisos {
                        Texto(permisos, fuente: .title3.weight(.semibold))
                    }
                }
            }
        case .cuenta:
            pasoCuenta
        case .listo:
            ScrollView {
                Texto(textoListo)
            }
        }
    }

    @ViewBuilder private var pasoCuenta: some View {
        switch cuenta.estado {
        case .conectada(let email):
            ScrollView { Texto("Sesión iniciada como \(email). Toca Continuar.") }
        case .sinPlataforma:
            ScrollView { Texto("Esta versión de la app todavía no tiene servidor, así que no se puede crear la cuenta. De momento puedes continuar sin ella; cuando el servidor esté disponible, la app te la pedirá.") }
        case .sinCuenta:
            // El aviso va dentro del formulario y se desplaza con él: encima, con letra de
            // accesibilidad, empujaba los campos fuera de la pantalla y no se podía crear la
            // cuenta, que es obligatoria (hallazgo de la auditoría D11).
            FormularioDeAcceso(cuenta: cuenta, obligatoria: true,
                               aviso: voiceOver ? nil : "Para escribir el correo y la contraseña sin ver la pantalla, activa VoiceOver: di a Siri «Activa VoiceOver», o pide ayuda a otra persona solo para este paso.")
        }
    }

    // MARK: - Textos

    private var titulo: String {
        switch paso {
        case .presentacion: return "Bienvenido a BuscaObjetos"
        case .uso: return "Cómo se usa"
        case .permisos: return "Permisos"
        case .cuenta: return "Tu cuenta"
        case .listo: return "Todo listo"
        }
    }

    static let textoPresentacion = """
        Esta app te ayuda a encontrar objetos de casa, como las gafas, las llaves o el mando de la tele.

        Dices qué buscas, mueves el móvil despacio a tu alrededor y la app te guía hasta el objeto con vibraciones, sonidos y voz. También te avisa si hay un obstáculo cerca.

        Todo se hace en el propio iPhone: las imágenes y tu voz no salen del teléfono.
        """

    private var textoUso: String {
        if voiceOver {
            return "Con VoiceOver: en la pantalla de búsqueda, toca dos veces y di qué buscas. El Magic Tap, doble toque con dos dedos, hace lo mismo desde cualquier sitio. Cuando te pregunte si lo tienes, toca dos veces y responde: sí, todavía no, o no es esto. El resto de órdenes están en el rotor de acciones, deslizando hacia arriba o hacia abajo. Prueba ahora en la zona de práctica."
        }
        return "Toda la pantalla de búsqueda responde a gestos, sin buscar botones: toca dos veces para hablar, un toque para saber dónde está el objeto, mantén pulsado cuando lo tengas y desliza hacia abajo para cancelar. Cuando te pregunte si lo tienes, toca dos veces y responde: sí, todavía no, o no es esto. Prueba ahora: toca dos veces en el centro de la pantalla."
    }

    static let textoPermisos = """
        La app necesita tres permisos:

        La cámara, para ver los objetos y medir distancias.
        El micrófono, para oír qué buscas.
        El reconocimiento de voz, para entender la frase dentro del iPhone.

        Al tocar Dar permisos, iOS te preguntará tres veces. Elige Permitir en cada una.
        """

    private var textoListo: String {
        let gestos = voiceOver ? "Toca dos veces la zona de búsqueda o haz Magic Tap" : "Toca dos veces la pantalla"
        return """
            Sujeta el móvil delante de ti, a la altura del pecho, con la pantalla hacia ti y la cámara hacia delante.

            \(gestos) y di qué buscas. Después gira despacio: cuanto más cerca estés, más rápida será la vibración.

            Una vibración grave y sostenida avisa de un obstáculo.

            La ayuda está siempre en Ajustes.
            """
    }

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
        case .presentacion: return cabecera + Self.textoPresentacion + " Toca el botón Continuar, en la parte de abajo de la pantalla."
        case .uso: return cabecera + textoUso
        case .permisos: return cabecera + Self.textoPermisos + " El botón está abajo."
        case .cuenta:
            switch cuenta.estado {
            case .conectada: return cabecera + "Ya tienes la sesión iniciada. Toca Continuar, abajo."
            case .sinPlataforma: return cabecera + "Esta versión aún no tiene servidor. Toca Continuar, abajo."
            case .sinCuenta: return cabecera + "Necesitas una cuenta. Para escribir sin ver la pantalla, activa VoiceOver diciendo a Siri: activa VoiceOver."
            }
        case .listo: return cabecera + textoListo + " Toca Empezar, abajo."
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
        let faltan = [camara ? nil : "la cámara", microfono ? nil : "el micrófono", voz ? nil : "el reconocimiento de voz"]
            .compactMap { $0 }
        let texto = faltan.isEmpty
            ? "Permisos concedidos. Toca Continuar."
            : "Falta permiso para \(faltan.joined(separator: ", ")). Sin él la app no podrá \(camara ? "entenderte" : "ver los objetos"). Puedes darlo después en la app Ajustes del iPhone, en BuscaObjetos. Toca Continuar."
        permisos = texto
        coordinador.decir(texto)
        foco = .continuar
    }
}

/// Texto de la bienvenida: letra grande y márgenes cómodos. Cada párrafo es un elemento propio, así
/// VoiceOver avanza de párrafo en párrafo en vez de leer un bloque largo de una vez (D11).
private struct Texto: View {
    let texto: String
    let fuente: Font
    init(_ texto: String, fuente: Font = .title3) {
        self.texto = texto
        self.fuente = fuente
    }

    private var parrafos: [String] {
        texto.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(parrafos.enumerated()), id: \.offset) { _, parrafo in
                // Las líneas de una enumeración («La cámara…», «El micrófono…») también por separado.
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(parrafo.components(separatedBy: "\n").enumerated()), id: \.offset) { _, linea in
                        Text(linea).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .font(fuente)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }
}
