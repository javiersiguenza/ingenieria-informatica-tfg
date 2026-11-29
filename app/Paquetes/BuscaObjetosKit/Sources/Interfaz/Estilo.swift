// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Colores legibles (D11, auditoría de accesibilidad). La auditoría de Xcode marcó tres colores del
// sistema por debajo del contraste 4,5:1 de WCAG 2.2 (1.4.3) en modo claro:
//  - el gris secundario de los encabezados y pies de los formularios y de los valores (~3,2:1);
//  - el azul de acento de botones y enlaces (~3,6:1);
//  - el rojo de los mensajes de error (3,55:1).
// Aquí se sustituyen por variantes que cumplen en modo claro y oscuro (peor caso: apoyo 7,1:1,
// acento 5,5:1, error 6,2:1; detalle en app/AUDITORIA_ACCESIBILIDAD.md). Con «Aumentar contraste»
// se oscurecen (o aclaran) un poco más.

import SwiftUI
import UIKit

enum Estilo {
    /// Texto de apoyo (encabezados, pies, valores): ≥ 7:1 sobre los fondos de los formularios.
    static let textoDeApoyo = Color(uiColor: UIColor { rasgos in
        let alto = rasgos.accessibilityContrast == .high
        return rasgos.userInterfaceStyle == .dark
            ? UIColor(white: alto ? 0.88 : 0.78, alpha: 1)
            : UIColor(white: alto ? 0.22 : 0.32, alpha: 1)
    })

    /// Acento de botones y enlaces: ≥ 5,5:1 sobre blanco y sobre el gris de los formularios
    /// (claro) y sobre las celdas oscuras.
    static let acento = Color(uiColor: UIColor { rasgos in
        let alto = rasgos.accessibilityContrast == .high
        return rasgos.userInterfaceStyle == .dark
            ? UIColor(red: alto ? 0.60 : 0.45, green: alto ? 0.80 : 0.70, blue: 1.0, alpha: 1)
            : UIColor(red: 0.0, green: alto ? 0.30 : 0.36, blue: alto ? 0.72 : 0.80, alpha: 1)
    })

    /// Texto sobre un fondo de color de acento (botón principal de la bienvenida).
    static let textoSobreAcento = Color(uiColor: UIColor { rasgos in
        rasgos.userInterfaceStyle == .dark ? .black : .white
    })

    /// Mensajes de error: ≥ 4,5:1 sobre blanco (claro) y sobre las celdas oscuras.
    static let error = Color(uiColor: UIColor { rasgos in
        rasgos.userInterfaceStyle == .dark
            ? UIColor(red: 1.0, green: 0.50, blue: 0.47, alpha: 1)
            : UIColor(red: 0.72, green: 0.0, blue: 0.0, alpha: 1)
    })
}

extension View {
    /// Encabezados, pies de sección y valores secundarios con contraste suficiente.
    func textoDeApoyo() -> some View { foregroundStyle(Estilo.textoDeApoyo) }
}

/// Mensaje de error de un formulario: icono y texto en rojo legible, leído como «Error: …».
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
