// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Privacidad (D16; RNF-10, art. 7 y 13 del RGPD), siguiendo la guía de D18 (app/GUIA_INTERACCION.md §5):
//  - Activar el envío de métricas abre antes el texto informativo; solo «Aceptar y activar» lo
//    activa (consentimiento informado, con la versión del texto guardada). Desactivarlo es un toque
//    (retirar el consentimiento tan fácil como darlo, art. 7.3).
//  - «Borrar mis métricas» pide confirmación, borra del servidor y del teléfono y solo se da por
//    hecho cuando el servidor lo confirma; los errores se anuncian y reciben el foco de VoiceOver.
//  - Los textos informativos completos de la cuenta y de las métricas, a un toque.

import Datos
import SwiftUI

struct PantallaPrivacidad: View {
    let metricas: RegistroDeMetricasLocal?
    @State private var pidiendoConsentimiento = false
    @State private var confirmandoBorrado = false
    @State private var error: String?
    @AccessibilityFocusState private var focoEnError: Bool

    var body: some View {
        FormularioRastro {
            if let metricas {
                Section {
                    Toggle("Enviar métricas anónimas", isOn: Binding(
                        get: { metricas.envioActivo },
                        set: { activar in
                            if activar {
                                pidiendoConsentimiento = true
                            } else {
                                metricas.desactivarEnvio()
                                anunciar("Envío desactivado. No se enviará nada más.")
                            }
                        }))
                        .disabled(!metricas.envioDisponible || metricas.borrando)
                        .accessibilityHint(metricas.envioDisponible ? "" : "No disponible: esta versión de la app no tiene servidor")
                    FilaConValor("Búsquedas guardadas en el teléfono", valor: "\(metricas.estado.recuento.total)")
                    if metricas.envioDisponible {
                        FilaConValor("Pendientes de enviar", valor: "\(metricas.estado.recuento.pendientes)")
                    }
                } header: {
                    Text("Métricas")
                        .textoDeApoyo()
                } footer: {
                    Text(metricas.envioDisponible
                         ? "Tiempos y resultados de cada búsqueda, sin imágenes, sin sonido y sin relación con tu cuenta. Se guardan en el teléfono y solo se envían si lo activas."
                         : "Esta versión de la app no tiene servidor: las métricas solo se guardan en el teléfono.")
                        .textoDeApoyo()
                }

                if let error {
                    Section {
                        MensajeDeError(texto: error)
                            .accessibilityFocused($focoEnError)
                    }
                }

                Section {
                    Button(role: .destructive) { confirmandoBorrado = true } label: {
                        HStack {
                            Text(metricas.borrando ? "Un momento…" : "Borrar mis métricas")
                                .foregroundStyle(Estilo.error)
                            Spacer()
                            if metricas.borrando { ProgressView() }
                        }
                    }
                    .disabled(metricas.borrando)
                } footer: {
                    Text("Borra del servidor todas las métricas enviadas desde este teléfono y también las guardadas en él, y desactiva el envío. No se puede deshacer.")
                        .textoDeApoyo()
                }
            }

            Section {
                NavigationLink("Privacidad de la cuenta") {
                    PantallaTextoInformativo(titulo: "Privacidad de la cuenta", apartados: TextoDePrivacidad.cuenta)
                }
                NavigationLink("Privacidad de las métricas") {
                    PantallaTextoInformativo(titulo: "Privacidad de las métricas", apartados: TextoDePrivacidad.metricas)
                }
            } header: {
                Text("Cómo se tratan tus datos")
                    .textoDeApoyo()
            } footer: {
                Text("La cuenta se borra desde Ajustes, Cuenta. Las imágenes, la voz y tus búsquedas no salen nunca del teléfono.")
                    .textoDeApoyo()
            }
        }
        .navigationTitle("Privacidad")
        .sheet(isPresented: $pidiendoConsentimiento) {
            ConsentimientoDeMetricas { aceptado in
                pidiendoConsentimiento = false
                if aceptado, let metricas {
                    metricas.activarEnvio(aceptando: TextoDePrivacidad.version)
                    anunciar("Envío activado")
                }
            }
        }
        .alert("¿Borrar tus métricas?", isPresented: $confirmandoBorrado) {
            Button("Borrar", role: .destructive) { borrar() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Se borrarán del servidor y de este teléfono todas las métricas de tus búsquedas, y el envío quedará desactivado. No se puede deshacer.")
        }
    }

    private func borrar() {
        guard let metricas else { return }
        error = nil
        anunciar("Un momento")
        Task {
            if let fallo = await metricas.borrarMisMetricas() {
                error = fallo
                anunciar("Error: " + fallo)
                try? await Task.sleep(for: .milliseconds(300))
                focoEnError = true
            } else {
                anunciar("Métricas borradas del servidor y del teléfono")
            }
        }
    }
}

/// Texto informativo antes de activar el envío: resumen, texto completo y dos botones explícitos.
private struct ConsentimientoDeMetricas: View {
    let responder: (Bool) -> Void

    var body: some View {
        NavigationStack {
            FormularioRastro {
                Section {
                    Text(TextoDePrivacidad.resumenDeLasMetricas)
                }
                ApartadosInformativos(apartados: TextoDePrivacidad.metricas)
                Section {
                    Button("Aceptar y activar el envío") { responder(true) }
                        .font(.headline)
                    Button("No activar", role: .cancel) { responder(false) }
                }
            }
            .navigationTitle("Enviar métricas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { responder(false) } }
            }
        }
        .interactiveDismissDisabled()  // cerrar sin elegir no debe dejar el interruptor a medias
        .accessibilityAction(.escape) { responder(false) }
    }
}

/// Texto informativo completo en una pantalla propia.
struct PantallaTextoInformativo: View {
    let titulo: String
    let apartados: [ApartadoInformativo]

    var body: some View {
        FormularioRastro { ApartadosInformativos(apartados: apartados) }
            .navigationTitle(titulo)
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// Cada apartado como sección con su título de encabezado: con el rotor de VoiceOver en
/// «Encabezados» se salta de uno a otro.
struct ApartadosInformativos: View {
    let apartados: [ApartadoInformativo]

    var body: some View {
        ForEach(apartados) { apartado in
            Section {
                Text(apartado.cuerpo)
            } header: {
                Text(apartado.titulo).accessibilityAddTraits(.isHeader)
                    .textoDeApoyo()
            }
        }
        Section {
            Text("Versión del texto: \(TextoDePrivacidad.version)").font(.footnote).textoDeApoyo()
        }
    }
}
