// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Sistema visual de Rastro (2026-12-02; sustituye a los colores de D11, que ya cumplían el
// contraste pero no tenían identidad). La app es siempre oscura (UIUserInterfaceStyle = Dark):
//  - Fondo tinta y acento ámbar: amarillo sobre casi negro es la combinación que más usan las
//    personas con baja visión, y encaja con la imagen de la cámara de la pantalla de búsqueda.
//  - El color siempre significa lo mismo y nunca es la única pista (WCAG 2.2, 1.4.1): menta = «lo
//    veo», gris = «lo recuerdo», coral = peligro, ámbar = acción o búsqueda en marcha. Siempre van
//    con texto, icono y vibración.
//  - Contraste medido (WCAG 2.2, 1.4.3 y 1.4.11), peor caso sobre la superficie más clara (elevada):
//    texto 14,6:1, secundario 8,8:1, apoyo 6,7:1, ámbar 10,1:1, menta 8,4:1, coral 5,7:1; tinta
//    sobre ámbar 13,1:1. Con «Aumentar contraste» el texto secundario y de apoyo se aclaran.
//  - Letra del sistema en su variante redondeada (se aplica en la raíz): crece con Dynamic Type.
// Detalle y cálculo en app/Marca/README.md.

import SwiftUI
import UIKit

enum Estilo {
    private static func rgb(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    private static func segunContraste(_ normal: UInt32, _ alto: UInt32) -> Color {
        Color(uiColor: UIColor { $0.accessibilityContrast == .high ? rgb(alto) : rgb(normal) })
    }

    // MARK: - Superficies

    /// Fondo de todas las pantallas.
    static let fondo = Color(uiColor: rgb(0x0B1020))
    /// Filas de los formularios y tarjetas.
    static let superficie = Color(uiColor: rgb(0x161D33))
    /// Elementos sobre una superficie (zona de práctica, controles).
    static let elevada = Color(uiColor: rgb(0x1F2842))
    /// Borde fino de tarjetas: no transmite información, solo separa.
    static let borde = Color(uiColor: rgb(0x2E3858))

    // MARK: - Texto

    static let texto = Color.white
    static let textoSecundario = segunContraste(0xC3C9DD, 0xDDE1EE)
    /// Encabezados, pies de sección y valores secundarios (≥ 6,7:1).
    static let textoDeApoyo = segunContraste(0xA9B0C7, 0xC9CEE0)

    // MARK: - Color con significado

    /// Acción principal y búsqueda en marcha.
    static let ambar = Color(uiColor: rgb(0xFFD23F))
    /// El objeto se está viendo ahora mismo.
    static let menta = Color(uiColor: rgb(0x3DDCB4))
    /// Peligro y errores.
    static let coral = Color(uiColor: rgb(0xFF7A6E))
    /// Se guía con lo que se recuerda, no con lo que se ve.
    static let gris = Color(uiColor: rgb(0x9AA3BD))

    /// Acento de botones, enlaces e interruptores (nombre conservado de D11).
    static let acento = ambar
    /// Texto sobre ámbar, menta o coral.
    static let textoSobreAcento = Color(uiColor: rgb(0x0B1020))
    /// Mensajes de error.
    static let error = coral
}

extension View {
    /// Encabezados, pies de sección y valores secundarios con contraste suficiente.
    func textoDeApoyo() -> some View { foregroundStyle(Estilo.textoDeApoyo) }
}

/// Mensaje de error de un formulario: icono y texto en coral legible, leído como «Error: …».
struct MensajeDeError: View {
    let texto: String

    var body: some View {
        Label(texto, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(Estilo.error)
            .accessibilityLabel("Error: \(texto)")
    }
}

/// Fila con etiqueta y valor; el valor con contraste suficiente (el gris por defecto no llega).
struct FilaConValor: View {
    let etiqueta: String
    let valor: String

    init(_ etiqueta: String, valor: String) {
        self.etiqueta = etiqueta
        self.valor = valor
    }

    var body: some View {
        LabeledContent {
            Text(valor).textoDeApoyo()
        } label: {
            Text(etiqueta)
        }
    }
}

/// Formulario con los colores de Rastro: fondo tinta y filas en la superficie. Se comporta como
/// `Form` para VoiceOver (mismo orden y mismos controles).
struct FormularioRastro<Contenido: View>: View {
    @ViewBuilder let contenido: Contenido

    var body: some View {
        Form {
            // Group reparte el modificador entre las secciones: cada fila toma la superficie.
            Group { contenido }
                .listRowBackground(Estilo.superficie)
        }
        .scrollContentBackground(.hidden)
        .background(Estilo.fondo)
    }
}

/// Botón principal: cápsula ámbar a todo el ancho, ≥ 64 pt de alto y texto tinta (13,1:1).
/// Desactivado pasa a la superficie elevada con texto secundario (sigue legible, 8,8:1).
struct EstiloBotonPrincipal: ButtonStyle {
    @Environment(\.isEnabled) private var activo
    @Environment(\.accessibilityReduceMotion) private var sinMovimiento

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title3.weight(.bold))
            .multilineTextAlignment(.center)
            .foregroundStyle(activo ? Estilo.textoSobreAcento : Estilo.textoSecundario)
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(activo ? Estilo.ambar : Estilo.elevada, in: Capsule())
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed && !sinMovimiento ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Botón redondo con icono (atrás, ajustes): 56 pt, por encima de los 44 pt mínimos.
struct EstiloBotonRedondo: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title2.weight(.semibold))
            .foregroundStyle(Estilo.texto)
            .frame(width: 56, height: 56)
            .background(Estilo.elevada.opacity(configuration.isPressed ? 0.7 : 0.92), in: Circle())
            .overlay(Circle().strokeBorder(Estilo.borde, lineWidth: 1))
    }
}
