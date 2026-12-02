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

struct FormularioDeAcceso: View {
    enum Modo: String, CaseIterable, Identifiable {
        case entrar = "Iniciar sesión", crear = "Crear cuenta"
        var id: String { rawValue }
    }

    enum Campo { case email, contrasena, error }

    let cuenta: GestorDeCuenta
    /// En la bienvenida la cuenta es obligatoria: cambia el texto del pie.
    var obligatoria = false
    /// Texto que va antes del formulario, dentro de él (se desplaza con los campos).
    var aviso: String?
    @State private var modo = Modo.entrar
    @State private var email = ""
    @State private var contrasena = ""
    @State private var error: String?
    @State private var mostrandoPrivacidad = false
    @FocusState private var foco: Campo?
    @AccessibilityFocusState private var focoAccesible: Campo?
    @Environment(\.dynamicTypeSize) private var tamanoDeLetra

    var body: some View {
        FormularioRastro {
            if let aviso {
                Section { Text(aviso) }
            }
            Section {
                // El control segmentado de iOS no crece con el tamaño de letra: con letra de
                // accesibilidad se muestran las dos opciones como filas (auditoría D11).
                if tamanoDeLetra.isAccessibilitySize {
                    Picker("Qué quieres hacer", selection: $modo) {
                        ForEach(Modo.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } else {
                    Picker("Qué quieres hacer", selection: $modo) {
                        ForEach(Modo.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            } footer: {
                Group {
                    Text(obligatoria
                         ? "Para usar la app necesitas una cuenta. Si ya tienes una, inicia sesión; si no, elige Crear cuenta. Guarda tus preferencias de voz, sonido y vibración y los objetos a los que pongas nombre."
                         : "Sirve para guardar tus preferencias de voz, sonido y vibración y los objetos a los que pongas nombre, y recuperarlos en otro iPhone.")
                }
                .textoDeApoyo()
            }

            Section {
                TextField("Correo electrónico", text: $email)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($foco, equals: .email)
                    .onSubmit { foco = .contrasena }
                SecureField("Contraseña", text: $contrasena)
                    .textContentType(modo == .crear ? .newPassword : .password)
                    .submitLabel(.go)
                    .focused($foco, equals: .contrasena)
                    .onSubmit { enviar() }
                    .accessibilityHint(modo == .crear ? "Al menos \(ValidacionDeCuenta.longitudMinima) caracteres" : "")
            } footer: {
                Group {
                    if modo == .crear {
                        Text("Al menos \(ValidacionDeCuenta.longitudMinima) caracteres, sin más reglas. No hay forma de recuperar una contraseña olvidada: deja que el llavero de iOS la guarde.")
                    }
                }
                .textoDeApoyo()
            }

            if let error {
                Section {
                    MensajeDeError(texto: error)
                        .accessibilityFocused($focoAccesible, equals: .error)
                }
            }

            Section {
                Button(action: enviar) {
                    HStack {
                        Text(cuenta.ocupado ? "Un momento…" : modo.rawValue)
                            .font(.headline)
                        Spacer()
                        if cuenta.ocupado { ProgressView() }
                    }
                }
                .disabled(cuenta.ocupado)
            } footer: {
                Group {
                    if modo == .crear {
                        // Primera capa del texto informativo (art. 13 del RGPD, D16); la segunda, a un toque.
                        Text(TextoDePrivacidad.resumenDeLaCuenta)
                    }
                }
                .textoDeApoyo()
            }

            if modo == .crear {
                Section {
                    Button("Información sobre privacidad") { mostrandoPrivacidad = true }
                }
            }
        }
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
