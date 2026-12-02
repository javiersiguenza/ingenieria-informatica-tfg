// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Ajustes (D18): voz, sonido y vibración; cuenta (D13); privacidad (D16: envío y borrado de las
// métricas y textos informativos); ayuda; modo de pruebas y, con él, evaluación (D17: escenario y
// exportación de las métricas). Formulario estándar de SwiftUI:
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
    @Environment(\.dynamicTypeSize) private var tamanoDeLetra

    var body: some View {
        NavigationStack {
            FormularioRastro {
                Section {
                    Toggle("Avisos por voz", isOn: $ajustes.vozActiva)
                    VStack(alignment: .leading) {
                        Text("Velocidad de la voz").accessibilityHidden(true)
                        Slider(value: $ajustes.velocidadVoz, in: 0...1, step: 0.1) {
                            Text("Velocidad de la voz")
                        } minimumValueLabel: { extremo("Lenta") } maximumValueLabel: { extremo("Rápida") }
                            .accessibilityValue(AjustesDeLaApp.textoDeVelocidad(ajustes.velocidadVoz))
                    }
                    Toggle("Sonido de guiado", isOn: $ajustes.guiaSonora)
                    VStack(alignment: .leading) {
                        Text("Intensidad de la vibración").accessibilityHidden(true)
                        Slider(value: $ajustes.intensidadHaptica, in: 0...1, step: 0.1) {
                            Text("Intensidad de la vibración")
                        } minimumValueLabel: { extremo("Suave") } maximumValueLabel: { extremo("Fuerte") }
                            .accessibilityValue(AjustesDeLaApp.textoDeIntensidad(ajustes.intensidadHaptica))
                    }
                    Button("Probar la voz") {
                        decir("Así suena la voz de la aplicación.")
                    }
                } header: {
                    Text("Voz, sonido y vibración")
                        .textoDeApoyo()
                } footer: {
                    Text("Con VoiceOver activado, la app habla con la voz y la velocidad de VoiceOver.")
                        .textoDeApoyo()
                }

                if rutaLentaDisponible {
                    Section {
                        Toggle("Comprobar lo que encuentra", isOn: $ajustes.comprobacionAutomatica)
                    } header: {
                        Text("Búsqueda")
                            .textoDeApoyo()
                    } footer: {
                        Text("Cuando cree haber encontrado el objeto, lo comprueba con el modelo de visión antes de guiarte (un segundo y medio). Si no le parece el objeto, busca en otro sitio y vuelve a él si no encuentra nada mejor.")
                            .textoDeApoyo()
                    }
                }

                if let diccionario = coordinador.diccionarioCargado {
                    Section {
                        NavigationLink {
                            PantallaMisObjetos(vocabulario: vocabulario, diccionario: diccionario)
                        } label: {
                            FilaConValor("Mis objetos", valor: "\(vocabulario.objetos.count)")
                        }
                    } footer: {
                        Text("Tus cosas con el nombre que tú les das. Se buscan por voz, como cualquier otro objeto.")
                            .textoDeApoyo()
                    }
                }

                Section {
                    NavigationLink {
                        PantallaCuenta(cuenta: cuenta)
                    } label: {
                        FilaConValor("Cuenta", valor: textoDeCuenta)
                    }
                } header: {
                    Text("Cuenta").textoDeApoyo()
                }

                Section {
                    NavigationLink("Privacidad") {
                        PantallaPrivacidad(metricas: coordinador.metricasLocales)
                    }
                } footer: {
                    Text("Envío de métricas, borrar tus métricas y cómo se tratan tus datos.")
                        .textoDeApoyo()
                }

                Section {
                    Button("Escuchar la ayuda de los gestos") {
                        decir(InteraccionSinVista.ayuda(rutaLentaDisponible: rutaLentaDisponible, voiceOver: UIAccessibility.isVoiceOverRunning))
                    }
                } header: {
                    Text("Ayuda").textoDeApoyo()
                }

                Section {
                    Toggle("Modo de pruebas", isOn: $ajustes.modoDePruebas)
                    if ajustes.modoDePruebas, let metricas = coordinador.metricasLocales {
                        NavigationLink {
                            PantallaEvaluacion(metricas: metricas)
                        } label: {
                            FilaConValor("Evaluación", valor: metricas.escenario?.nombre ?? "Sin escenario")
                        }
                    }
                    if ajustes.modoDePruebas {
                        // Repite la bienvenida sin reinstalar (reinstalar borraría las métricas del teléfono).
                        Button("Ver la bienvenida otra vez") {
                            cerrar()
                            ajustes.bienvenidaCompletada = false
                        }
                    }
                } header: {
                    Text("Desarrollo")
                        .textoDeApoyo()
                } footer: {
                    Text("Muestra el panel de diagnóstico, el selector de objetos, la caja del detector y la evaluación (escenario de las pruebas y exportación de las métricas). Es para el desarrollo de la app.")
                        .textoDeApoyo()
                }

                Section {
                    FilaConValor("Versión", valor: version)
                }
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Listo") { cerrar() } }
            }
        }
        .tint(Estilo.acento)
        .fontDesign(.rounded)
        .preferredColorScheme(.dark)
        .accessibilityAction(.escape) { cerrar() }
    }

    /// Extremo de un deslizador: solo visual (VoiceOver ya lee el valor en palabras) y oculto con
    /// letra de accesibilidad, donde se partía en sílabas y dejaba el deslizador sin sitio (D11).
    @ViewBuilder private func extremo(_ texto: String) -> some View {
        if !tamanoDeLetra.isAccessibilitySize {
            Text(texto).accessibilityHidden(true)
        }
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
