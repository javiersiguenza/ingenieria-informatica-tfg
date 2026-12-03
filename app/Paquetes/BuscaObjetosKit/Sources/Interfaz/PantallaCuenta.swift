// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Cuenta (RF-14, RNF-11; D13; obligatoria desde 2026-11-19; texto informativo de D16) siguiendo la guía de D18 (app/GUIA_INTERACCION.md §5):
//  - Un único formulario para entrar o crear la cuenta; el modo se elige arriba y el botón dice
//    exactamente qué va a hacer.
//  - Campos con etiqueta propia, tipo de contenido para el llavero de iOS (autorrellenar y guardar
//    la contraseña) y orden de foco natural (correo → contraseña → botón; «Siguiente» en el teclado).
//  - Los errores se anuncian con VoiceOver, aparecen como texto bajo el formulario y el foco salta a
//    ellos; el éxito también se anuncia. Mientras hay una petición en marcha se dice «Un momento».
//  - Borrar la cuenta pide confirmación y solo se da por hecho cuando el servidor lo confirma.

import Datos
import SwiftUI

struct PantallaCuenta: View {
    let cuenta: GestorDeCuenta

    var body: some View {
        Group {
            switch cuenta.estado {
            case .sinPlataforma:
                FormularioRastro {
                    Section {
                        Text("Esta versión de la app no tiene servidor configurado, así que no se puede crear una cuenta. La app funciona entera sin ella.")
                    }
                }
            case .sinCuenta:
                FormularioDeAcceso(cuenta: cuenta)
                    .background(Estilo.fondo.ignoresSafeArea())
            case .conectada(let email):
                CuentaAbierta(cuenta: cuenta, email: email)
            }
        }
        .navigationTitle("Cuenta")
    }
}

/// Avisa a VoiceOver de un texto (errores y confirmaciones).
@MainActor
func anunciar(_ texto: String) {
    UIAccessibility.post(notification: .announcement, argument: texto)
}

/// Formulario para entrar o crear la cuenta, con el aspecto de la bienvenida (2026-12-03:
/// el `Form` estándar desentonaba con el resto). Mismos controles nativos debajo, así que
/// VoiceOver, el llavero de iOS y el teclado se comportan igual:
///  - El modo se elige con dos botones en cápsula (el elegido en ámbar y con el rasgo «seleccionado»);
///    con letra de accesibilidad se apilan.
///  - Cada campo lleva su etiqueta visible encima (oculta a VoiceOver, que lee la del campo) y un borde
///    ámbar mientras tiene el foco. Los iconos son decorativos.
///  - El botón principal es la cápsula ámbar de la bienvenida y dice exactamente qué va a hacer.
struct FormularioDeAcceso<Cabecera: View>: View {
    enum Modo: String, CaseIterable, Identifiable {
        case entrar = "Iniciar sesión", crear = "Crear cuenta"
        var id: String { rawValue }
    }

    enum Campo { case email, contrasena, error }

    let cuenta: GestorDeCuenta
    /// En la bienvenida la cuenta es obligatoria: cambia la explicación.
    var obligatoria = false
    /// Aviso destacado antes de los campos (se desplaza con ellos).
    var aviso: String?
    /// Lo que va encima del formulario, dentro del desplazamiento (el título del paso).
    let cabecera: Cabecera
    @State private var modo = Modo.entrar
    @State private var email = ""
    @State private var contrasena = ""
    @State private var error: String?
    @State private var mostrandoPrivacidad = false
    @FocusState private var foco: Campo?
    @AccessibilityFocusState private var focoAccesible: Campo?
    @Environment(\.dynamicTypeSize) private var tamanoDeLetra

    init(cuenta: GestorDeCuenta, obligatoria: Bool = false, aviso: String? = nil,
         @ViewBuilder cabecera: () -> Cabecera) {
        self.cuenta = cuenta
        self.obligatoria = obligatoria
        self.aviso = aviso
        self.cabecera = cabecera()
    }

    private var letraGrande: Bool { tamanoDeLetra.isAccessibilitySize }

    var body: some View {
        ScrollViewReader { desplazamiento in
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                cabecera
                // En la bienvenida la explicación va como subtítulo de su encabezado.
                if !obligatoria {
                    Text("Sirve para guardar tus preferencias de voz, sonido y vibración y los objetos a los que pongas nombre, y recuperarlos en otro iPhone.")
                        .font(.title3)
                        .foregroundStyle(Estilo.textoSecundario)
                        .fixedSize(horizontal: false, vertical: true)
                }
                selectorDeModo
                if let aviso { tarjeta(aviso, simbolo: "info.circle.fill", color: Estilo.ambar) }
                campos
                if let error {
                    MensajeDeError(texto: error)
                        .font(.body.weight(.semibold))
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Estilo.coral.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))
                        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Estilo.coral, lineWidth: 1.5))
                        .accessibilityFocused($focoAccesible, equals: .error)
                }
                Button(action: enviar) {
                    HStack(spacing: 10) {
                        Text(cuenta.ocupado ? "Un momento…" : modo.rawValue)
                        if !cuenta.ocupado && !letraGrande {
                            Image(systemName: modo == .crear ? "person.badge.plus" : "arrow.right")
                                .accessibilityHidden(true)
                        }
                    }
                }
                .buttonStyle(EstiloBotonPrincipal())
                .disabled(cuenta.ocupado)
                if modo == .crear { privacidad }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        // El teclado tapa la mitad inferior: el campo con el foco se sube al centro.
        .onChange(of: foco) { _, campo in
            guard let campo else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                withAnimation(.easeOut(duration: 0.25)) { desplazamiento.scrollTo(campo, anchor: .center) }
            }
        }
        }
        .foregroundStyle(Estilo.texto)
        .onChange(of: modo) { error = nil }
        .sheet(isPresented: $mostrandoPrivacidad) {
            NavigationStack {
                PantallaTextoInformativo(titulo: "Privacidad de la cuenta", apartados: TextoDePrivacidad.cuenta)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Listo") { mostrandoPrivacidad = false } }
                    }
            }
            .accessibilityAction(.escape) { mostrandoPrivacidad = false }
        }
    }

    // MARK: - Partes

    /// Dos botones en cápsula dentro de una pista; el elegido en ámbar (13,1:1 con el texto tinta).
    private var selectorDeModo: some View {
        let disposicion = letraGrande ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        return disposicion {
            ForEach(Modo.allCases) { opcion in
                let elegido = opcion == modo
                Button { modo = opcion } label: {
                    Text(opcion.rawValue)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(elegido ? Estilo.textoSobreAcento : Estilo.textoSecundario)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(elegido ? Estilo.ambar : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(elegido ? .isSelected : [])
            }
        }
        .padding(5)
        .background(Estilo.superficie, in: Capsule())
        .overlay(Capsule().strokeBorder(Estilo.borde, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Qué quieres hacer")
    }

    private var campos: some View {
        VStack(alignment: .leading, spacing: 18) {
            CampoRastro(etiqueta: "Correo electrónico", simbolo: "envelope.fill", activo: foco == .email) {
                TextField("Correo electrónico", text: $email, // `verbatim`: con LocalizedStringKey el correo de ejemplo se convierte en enlace (azul).
                          prompt: Text(verbatim: "nombre@ejemplo.com").foregroundStyle(Estilo.textoDeApoyo))
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($foco, equals: .email)
                    .onSubmit { foco = .contrasena }
                    // Con `prompt`, VoiceOver tomaría el ejemplo como nombre del campo.
                    .accessibilityLabel("Correo electrónico")
            }
            .id(Campo.email)
            CampoRastro(etiqueta: "Contraseña", simbolo: "lock.fill", activo: foco == .contrasena,
                        pie: modo == .crear
                            ? "Al menos \(ValidacionDeCuenta.longitudMinima) caracteres, sin más reglas. No hay forma de recuperar una contraseña olvidada: deja que el llavero de iOS la guarde."
                            : nil) {
                SecureField("Contraseña", text: $contrasena,
                            prompt: Text(modo == .crear ? "Elige una contraseña" : "Tu contraseña").foregroundStyle(Estilo.textoDeApoyo))
                    .textContentType(modo == .crear ? .newPassword : .password)
                    .submitLabel(.go)
                    .focused($foco, equals: .contrasena)
                    .onSubmit { enviar() }
                    .accessibilityLabel("Contraseña")
                    .accessibilityHint(modo == .crear ? "Al menos \(ValidacionDeCuenta.longitudMinima) caracteres" : "")
            }
            .id(Campo.contrasena)
        }
    }

    /// Primera capa del texto informativo (art. 13 del RGPD, D16); la segunda, a un toque.
    private var privacidad: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(TextoDePrivacidad.resumenDeLaCuenta)
                .font(.footnote)
                .foregroundStyle(Estilo.textoDeApoyo)
                .fixedSize(horizontal: false, vertical: true)
            Button { mostrandoPrivacidad = true } label: {
                Label("Información sobre privacidad", systemImage: "hand.raised.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Estilo.ambar)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
        }
    }

    private func tarjeta(_ texto: String, simbolo: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if !letraGrande {
                Image(systemName: simbolo)
                    .font(.title3)
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
            }
            Text(texto)
                .font(.callout)
                .foregroundStyle(Estilo.textoSecundario)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Estilo.superficie, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Estilo.borde, lineWidth: 1))
    }

    private func enviar() {
        guard !cuenta.ocupado else { return }
        foco = nil
        error = nil
        anunciar("Un momento")
        Task {
            let resultado = modo == .crear
                ? await cuenta.crearCuenta(email: email, contrasena: contrasena)
                : await cuenta.iniciarSesion(email: email, contrasena: contrasena)
            if let resultado {
                error = resultado
                anunciar("Error: " + resultado)
                try? await Task.sleep(for: .milliseconds(300))
                focoAccesible = .error
            } else {
                contrasena = ""
                anunciar(modo == .crear ? "Cuenta creada. Sesión iniciada." : "Sesión iniciada.")
            }
        }
    }
}

extension FormularioDeAcceso where Cabecera == EmptyView {
    init(cuenta: GestorDeCuenta, obligatoria: Bool = false, aviso: String? = nil) {
        self.init(cuenta: cuenta, obligatoria: obligatoria, aviso: aviso) { EmptyView() }
    }
}

/// Campo de texto de Rastro: etiqueta encima, caja en la superficie elevada con icono y borde ámbar
/// con el foco (3 pt: el cambio no depende solo del color). La etiqueta visible no la lee VoiceOver,
/// que ya lee la del propio campo.
private struct CampoRastro<Campo: View>: View {
    let etiqueta: String
    let simbolo: String
    let activo: Bool
    var pie: String?
    @ViewBuilder let campo: Campo
    @Environment(\.dynamicTypeSize) private var tamanoDeLetra

    init(etiqueta: String, simbolo: String, activo: Bool, pie: String? = nil, @ViewBuilder campo: () -> Campo) {
        self.etiqueta = etiqueta
        self.simbolo = simbolo
        self.activo = activo
        self.pie = pie
        self.campo = campo()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(etiqueta)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Estilo.textoDeApoyo)
                .accessibilityHidden(true)
            HStack(spacing: 12) {
                if !tamanoDeLetra.isAccessibilitySize {
                    Image(systemName: simbolo)
                        .font(.body)
                        .foregroundStyle(activo ? Estilo.ambar : Estilo.textoDeApoyo)
                        .frame(width: 24)
                        .accessibilityHidden(true)
                }
                campo
                    .font(.title3)
                    .tint(Estilo.ambar)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 58)
            .background(Estilo.elevada, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18)
                .strokeBorder(activo ? Estilo.ambar : Estilo.borde, lineWidth: activo ? 3 : 1))
            if let pie {
                Text(pie)
                    .font(.footnote)
                    .foregroundStyle(Estilo.textoDeApoyo)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct CuentaAbierta: View {
    let cuenta: GestorDeCuenta
    let email: String
    @State private var confirmandoBorrado = false
    @State private var error: String?
    @AccessibilityFocusState private var focoEnError: Bool

    var body: some View {
        FormularioRastro {
            Section {
                FilaConValor("Correo", valor: email)
                if let sincronizacion = cuenta.ultimaSincronizacion {
                    Text(sincronizacion).font(.footnote)
                }
            } footer: {
                Text("Tus preferencias de voz, sonido y vibración y tus objetos se guardan en la cuenta cada vez que los cambias. Al cerrar la sesión tus objetos se borran de este teléfono, salvo los cambios que aún no se hayan podido subir. Si cierras la sesión o borras la cuenta, la app te pedirá entrar de nuevo antes de seguir.")
                    .textoDeApoyo()
            }

            if let error {
                Section {
                    MensajeDeError(texto: error)
                        .accessibilityFocused($focoEnError)
                }
            }

            Section {
                Button("Cerrar sesión") {
                    Task {
                        await cuenta.cerrarSesion()
                        anunciar("Sesión cerrada")
                    }
                }
                .disabled(cuenta.ocupado)
            }

            Section {
                Button(role: .destructive) { confirmandoBorrado = true } label: {
                    Text("Borrar la cuenta").foregroundStyle(Estilo.error)  // el rojo del sistema no llega a 4,5:1
                }
                    .disabled(cuenta.ocupado)
            } footer: {
                Text("Borra del servidor tu correo, tu contraseña, tus preferencias y tus objetos. No se puede deshacer. Las métricas anónimas no están ligadas a la cuenta y se borran aparte.")
                    .textoDeApoyo()
            }
        }
        .alert("¿Borrar la cuenta?", isPresented: $confirmandoBorrado) {
            Button("Borrar para siempre", role: .destructive) { borrar() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Se borrarán \(email), tus preferencias y tus objetos del servidor, y tus objetos de este teléfono. No se puede deshacer.")
        }
    }

    private func borrar() {
        error = nil
        anunciar("Un momento")
        Task {
            if let fallo = await cuenta.borrarCuenta() {
                error = fallo
                anunciar("Error: " + fallo)
                try? await Task.sleep(for: .milliseconds(300))
                focoEnError = true
            } else {
                anunciar("Cuenta borrada")
            }
        }
    }
}
