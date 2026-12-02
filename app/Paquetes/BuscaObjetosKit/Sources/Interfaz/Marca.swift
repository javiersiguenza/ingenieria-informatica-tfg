// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Marca de Rastro (2026-12-02): el logo (un rastro de puntos que crece hasta un objetivo, la misma
// geometría que app/Marca/generar_icono.swift), los anillos de pulso que acompañan a la búsqueda y
// la firma háptica. Todo es decorativo: oculto a VoiceOver, y con «Reducir movimiento» se queda
// quieto (WCAG 2.2, 2.3.3).

import SwiftUI
import UIKit

/// Logo de Rastro. Con `animado`, los puntos se encienden uno tras otro hacia el objetivo, como los
/// pulsos que se aceleran al acercarse.
struct LogoRastro: View {
    var color: Color = Estilo.ambar
    var animado = false
    @Environment(\.accessibilityReduceMotion) private var sinMovimiento

    /// Puntos del rastro en el lienzo de 1024 (centro, radio, opacidad en reposo).
    private static let rastro: [(CGFloat, CGFloat, CGFloat, Double)] = [
        (226, 790, 40, 0.42), (360, 672, 52, 0.64), (492, 556, 64, 0.86),
    ]

    var body: some View {
        if animado && !sinMovimiento {
            TimelineView(.animation) { contexto in
                lienzo(fase: contexto.date.timeIntervalSinceReferenceDate)
            }
        } else {
            lienzo(fase: nil)
        }
    }

    private func lienzo(fase: Double?) -> some View {
        Canvas { ctx, tamano in
            let k = min(tamano.width, tamano.height) / 1024
            func circulo(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: (x - r) * k, y: (y - r) * k, width: 2 * r * k, height: 2 * r * k))
            }
            // Ciclo de 2,4 s: cada punto se ilumina en su turno y el objetivo late al final.
            let t = fase.map { $0.truncatingRemainder(dividingBy: 2.4) / 2.4 }
            for (i, p) in Self.rastro.enumerated() {
                var opacidad = p.3
                if let t {
                    let centro = 0.15 + Double(i) * 0.18
                    opacidad = min(1, p.3 + 0.5 * max(0, 1 - abs(t - centro) / 0.12))
                }
                ctx.fill(circulo(p.0, p.1, p.2), with: .color(color.opacity(opacidad)))
            }
            var latido: CGFloat = 1
            if let t, t > 0.66 { latido = 1 + 0.08 * sin((t - 0.66) / 0.34 * .pi) }
            ctx.stroke(circulo(706, 338, 140 * latido), with: .color(color), lineWidth: 42 * k)
            ctx.fill(circulo(706, 338, 58), with: .color(color))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// Logo con el nombre al lado, para cabeceras.
struct MarcaConNombre: View {
    var body: some View {
        HStack(spacing: 8) {
            LogoRastro().frame(width: 28, height: 28)
            Text("Rastro").font(.headline.weight(.bold)).foregroundStyle(Estilo.texto)
        }
        .accessibilityHidden(true)
    }
}

/// Anillos concéntricos que se expanden desde el centro, como un sónar. Si `activo` es falso o está
/// activado «Reducir movimiento», se dibujan quietos.
struct AnillosDePulso: View {
    var color: Color = Estilo.ambar
    var activo = true
    /// Segundos que tarda un anillo en ir del centro al borde (más rápido = más cerca).
    var periodo: Double = 2.4
    var anillos = 3
    @Environment(\.accessibilityReduceMotion) private var sinMovimiento

    var body: some View {
        Group {
            if activo && !sinMovimiento {
                TimelineView(.animation) { contexto in
                    lienzo(fase: contexto.date.timeIntervalSinceReferenceDate / periodo)
                }
            } else {
                lienzo(fase: nil)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func lienzo(fase: Double?) -> some View {
        Canvas { ctx, tamano in
            let radioMaximo = min(tamano.width, tamano.height) / 2
            let centro = CGPoint(x: tamano.width / 2, y: tamano.height / 2)
            for i in 0..<anillos {
                // En movimiento, cada anillo va del 15 % al 100 % y se desvanece; quietos, repartidos.
                let progreso = fase.map { ($0 + Double(i) / Double(anillos)).truncatingRemainder(dividingBy: 1) }
                    ?? (Double(i + 1) / Double(anillos))
                let r = radioMaximo * (0.15 + 0.85 * progreso)
                let opacidad = fase == nil ? 0.55 - 0.15 * Double(i) : 0.7 * (1 - progreso)
                let caja = CGRect(x: centro.x - r, y: centro.y - r, width: 2 * r, height: 2 * r)
                ctx.stroke(Path(ellipseIn: caja), with: .color(color.opacity(opacidad)), lineWidth: 2.5)
            }
        }
    }
}

/// Firma háptica de Rastro: tres toques que se intensifican, como el rastro que llega al objetivo.
/// Se nota también con la pantalla apagada o con la cortina de VoiceOver.
@MainActor
enum FirmaHaptica {
    static func reproducir() {
        let generador = UIImpactFeedbackGenerator(style: .rigid)
        generador.prepare()
        for (i, intensidad) in [0.45, 0.7, 1.0].enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12 * Double(i)) {
                generador.impactOccurred(intensity: intensidad)
            }
        }
    }
}
