// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Ajustes (D18): voz, sonido y vibración; cuenta (D13); privacidad de las métricas (D12; el texto
// informativo y el borrado llegan con D16); ayuda; modo de pruebas. Formulario estándar de SwiftUI:
// VoiceOver lo recorre de arriba abajo, cada control tiene etiqueta y los deslizadores dicen su
// valor en palabras. Se cierra con «Listo» o con el gesto de escape de VoiceOver (Z con dos dedos).

import Datos
import Nucleo
import SwiftUI

struct PantallaAjustes: View {
    @Bindable var ajustes: AjustesDeLaApp
    let cuenta: GestorDeCuenta
    let vocabulario: GestorDeVocabulario
    let coordinador: CoordinadorDeBusqueda
    let rutaLentaDisponible: Bool
    let decir: (String) -> Void
    @Environment(\.dismiss) private var cerrar

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Avisos por voz", isOn: $ajustes.vozActiva)
                    VStack(alignment: .leading) {
                        Text("Velocidad de la voz").accessibilityHidden(true)
                        Slider(value: $ajustes.velocidadVoz, in: 0...1, step: 0.1) {
                            Text("Velocidad de la voz")
                        } minimumValueLabel: { Text("Lenta") } maximumValueLabel: { Text("Rápida") }
                            .accessibilityValue(AjustesDeLaApp.textoDeVelocidad(ajustes.velocidadVoz))
                    }
                    Toggle("Sonido de guiado", isOn: $ajustes.guiaSonora)
                    VStack(alignment: .leading) {
                        Text("Intensidad de la vibración").accessibilityHidden(true)
                        Slider(value: $ajustes.intensidadHaptica, in: 0...1, step: 0.1) {
                            Text("Intensidad de la vibración")
                        } minimumValueLabel: { Text("Suave") } maximumValueLabel: { Text("Fuerte") }
                            .accessibilityValue(AjustesDeLaApp.textoDeIntensidad(ajustes.intensidadHaptica))
                    }
                    Button("Probar la voz") {
                        decir("Así suena la voz de la aplicación.")
                    }
                } header: {
                    Text("Voz, sonido y vibración")
                } footer: {
                    Text("Con VoiceOver activado, la app habla con la voz y la velocidad de VoiceOver.")
                }

                if rutaLentaDisponible {
                    Section {
                        Toggle("Comprobar lo que encuentra", isOn: $ajustes.comprobacionAutomatica)
                    } header: {
                        Text("Búsqueda")
                    } footer: {
                        Text("Cuando cree haber encontrado el objeto, lo comprueba con el modelo de visión antes de guiarte (un segundo y medio). Si no le parece el objeto, busca en otro sitio y vuelve a él si no encuentra nada mejor.")
                    }
                }

                if let diccionario = coordinador.diccionarioCargado {
                    Section {
                        NavigationLink {
                            PantallaMisObjetos(vocabulario: vocabulario, diccionario: diccionario)
                        } label: {
                            LabeledContent("Mis objetos", value: "\(vocabulario.objetos.count)")
                        }
                    } footer: {
                        Text("Tus cosas con el nombre que tú les das. Se buscan por voz, como cualquier otro objeto.")
                    }
                }

                Section("Cuenta") {
                    NavigationLink {
                        PantallaCuenta(cuenta: cuenta)
                    } label: {
                        LabeledContent("Cuenta", value: textoDeCuenta)
                    }
                }

                Section {
                    if let metricas = coordinador.metricasLocales {
                        Toggle("Enviar métricas anónimas", isOn: Binding(get: { metricas.envioActivo },
                                                                        set: { metricas.envioActivo = $0 }))
                            .disabled(!metricas.envioDisponible)
                        LabeledContent("Búsquedas guardadas en el teléfono", value: "\(metricas.estado.recuento.total)")
                    }
                } header: {
                    Text("Privacidad")
                } footer: {
                    Text("Las métricas son tiempos y resultados de cada búsqueda, sin imágenes, sin sonido y sin relación con tu cuenta. El envío está desactivado si no lo activas.")
                }

                Section("Ayuda") {
                    Button("Escuchar la ayuda de los gestos") {
                        decir(InteraccionSinVista.ayuda(rutaLentaDisponible: rutaLentaDisponible, voiceOver: UIAccessibility.isVoiceOverRunning))
                    }
                }

                Section {
                    Toggle("Modo de pruebas", isOn: $ajustes.modoDePruebas)
                } header: {
                    Text("Desarrollo")
                } footer: {
                    Text("Muestra el panel de diagnóstico, el selector de objetos y la caja del detector. Es para el desarrollo de la app.")
                }

                Section {
                    LabeledContent("Versión", value: version)
                }
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Listo") { cerrar() } }
            }
        }
        .accessibilityAction(.escape) { cerrar() }
    }

    private var textoDeCuenta: String {
        switch cuenta.estado {
        case .sinPlataforma: return "No disponible"
        case .sinCuenta: return "Sin cuenta"
        case .conectada(let email): return email
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }
}
