// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Estado de la búsqueda para quien conserva algo de visión (D18; rediseño de Rastro, 2026-12-02).
// Solo visual: VoiceOver lee lo mismo como valor de la zona táctil y la voz de la app lo dice.
//  - Tarjeta arriba: etiqueta con icono y palabra («Lo veo», «Lo recuerdo», «Peligro»…), el objeto
//    en letra muy grande y la dirección y distancia. El color refuerza, nunca sustituye, al texto.
//  - En el centro, un indicador de dirección: anillos alrededor de ti y un punto donde está el
//    objeto. Los anillos laten más deprisa cuanto más cerca, como la vibración.
//  - Abajo, qué gesto toca ahora.
// Las tarjetas son casi opacas sobre la cámara (88 %), así el contraste no depende de la imagen.

import Nucleo
import SwiftUI

struct EstadoVisible: View {
    let coordinador: CoordinadorDeBusqueda
    let escuchando: Bool
    let transcripcion: String?

    var body: some View {
        let aspecto = Aspecto(coordinador)
        VStack(spacing: 0) {
            tarjeta(aspecto)
                .padding(.horizontal, 16)
                .padding(.top, 76)
            Spacer(minLength: 12)
            indicador(aspecto)
            Spacer(minLength: 12)
            pista(aspecto)
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
        }
        .animation(.easeOut(duration: 0.25), value: aspecto.etiqueta)
    }

    // MARK: - Tarjeta

    private func tarjeta(_ a: Aspecto) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(a.etiqueta, systemImage: a.simbolo)
                .font(.headline.weight(.bold))
                .foregroundStyle(Estilo.textoSobreAcento)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(a.color, in: Capsule())
            Text(a.titulo)
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(Estilo.texto)
                .lineLimit(3)
                .minimumScaleFactor(0.6)
            if let subtitulo = a.subtitulo {
                Text(subtitulo)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Estilo.textoSecundario)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(Estilo.fondo.opacity(0.88), in: RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(a.color, lineWidth: 2.5))
    }

    // MARK: - Indicador de dirección

    @ViewBuilder private func indicador(_ a: Aspecto) -> some View {
        if let azimut = a.azimut {
            ZStack {
                Circle().fill(Estilo.fondo.opacity(0.55))
                AnillosDePulso(color: a.color, activo: a.veLoQueBusca, periodo: a.periodo)
                GeometryReader { g in
                    let r = min(g.size.width, g.size.height) / 2 * 0.78
                    // 0 = delante (arriba); detrás se dibuja abajo.
                    let angulo = Double(max(-.pi, min(.pi, azimut)))
                    Circle()
                        .fill(a.color)
                        .frame(width: 34, height: 34)
                        .overlay(Circle().strokeBorder(Estilo.fondo, lineWidth: 3))
                        .position(x: g.size.width / 2 + r * sin(angulo), y: g.size.height / 2 - r * cos(angulo))
                }
                Circle().fill(Estilo.texto).frame(width: 14, height: 14)
            }
            .frame(width: 230, height: 230)
            .accessibilityHidden(true)
        } else if a.buscando {
            AnillosDePulso(color: Estilo.ambar, periodo: 2.0, anillos: 4)
                .frame(width: 230, height: 230)
        }
    }

    // MARK: - Pista inferior

    private func pista(_ a: Aspecto) -> some View {
        let texto = escuchando ? (transcripcion ?? "Te escucho…") : a.pista
        return HStack(spacing: 12) {
            Image(systemName: escuchando ? "waveform" : "hand.tap.fill")
                .font(.title2.weight(.semibold))
                .symbolEffect(.variableColor.iterative, isActive: escuchando)
            Text(texto)
                .font(.title2.weight(.semibold))
                .lineLimit(3)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
        .foregroundStyle(escuchando ? Estilo.textoSobreAcento : Estilo.texto)
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(escuchando ? Estilo.ambar : Estilo.fondo.opacity(0.88), in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(escuchando ? .clear : Estilo.borde, lineWidth: 1))
    }
}

/// Lo que se muestra en cada estado: palabra, icono, color, textos y dirección.
private struct Aspecto {
    var etiqueta: String
    var simbolo: String
    var color: Color
    var titulo: String
    var subtitulo: String?
    var pista = "Toca dos veces para hablar"
    var azimut: Float?
    var distancia: Float?
    var veLoQueBusca = false
    var buscando = false

    /// Más cerca = anillos más rápidos (0,6 s a menos de 30 cm, 2,4 s a partir de 1,2 m).
    var periodo: Double { distancia.map { Double(max(0.6, min(2.4, $0 * 2))) } ?? 2.4 }

    @MainActor init(_ c: CoordinadorDeBusqueda) {
        let nombre = c.consulta?.nombre.capitalizandoPrimera ?? ""
        if c.peligroReal {
            self.init(etiqueta: "Peligro", simbolo: "exclamationmark.triangle.fill", color: Estilo.coral,
                      titulo: "Obstáculo cerca", subtitulo: "Para y comprueba con la mano")
            return
        }
        switch c.estado {
        case .reposo:
            if c.obstaculo.nivel == .precaucion || c.obstaculo.nivel == .peligro {
                self.init(etiqueta: "Precaución", simbolo: "exclamationmark.triangle.fill", color: Estilo.ambar,
                          titulo: "Hay algo delante", subtitulo: nil)
            } else {
                self.init(etiqueta: "Listo", simbolo: "location.north.fill", color: Estilo.ambar,
                          titulo: "¿Qué buscas?", subtitulo: nil)
            }
        case .encontrado:
            self.init(etiqueta: "¿Lo tienes?", simbolo: "hand.raised.fill", color: Estilo.ambar,
                      titulo: "¿Tienes \(c.consulta?.nombre ?? "el objeto")?", subtitulo: "Mantén pulsado si lo tienes",
                      pista: "Toca dos veces y responde")
        case .verificando:
            self.init(etiqueta: "Comprobando", simbolo: "eye.fill", color: Estilo.ambar,
                      titulo: nombre, subtitulo: "Un momento…", pista: "Comprobando lo que tienes delante")
        case .guiando, .inspeccion, .fueraDeEncuadre:
            if let hace = c.vistoHace, let ancla = c.ancla {
                // Lo que se recuerda no se presenta como lo que se ve (2026-11-19).
                self.init(etiqueta: "Lo vi hace \(max(1, Int(hace.rounded()))) s", simbolo: "clock.arrow.circlepath",
                          color: Estilo.gris, titulo: nombre,
                          subtitulo: "\(ancla.direccion.corta) · \(Self.distancia(ancla.distancia))",
                          pista: "Gira despacio para volver a verlo", azimut: ancla.azimut, distancia: ancla.distancia)
            } else {
                let d = c.deteccion?.distancia ?? c.ancla?.distancia
                let azimut = c.ancla?.azimut ?? c.deteccion.map { Float($0.x + $0.ancho / 2 - 0.5) }
                let direccion = c.ancla?.direccion ?? c.deteccion?.direccion
                let partes = [direccion?.corta, d.map(Self.distancia)].compactMap { $0 }
                self.init(etiqueta: "Lo veo", simbolo: "eye.fill", color: Estilo.menta, titulo: nombre,
                          subtitulo: partes.isEmpty ? nil : partes.joined(separator: " · "),
                          pista: "Mantén pulsado cuando lo tengas", azimut: azimut ?? 0, distancia: d,
                          veLoQueBusca: true)
            }
        default:
            self.init(etiqueta: "Buscando", simbolo: "dot.radiowaves.left.and.right", color: Estilo.ambar,
                      titulo: nombre.isEmpty ? "Preparando…" : nombre, subtitulo: "Mueve el móvil despacio a tu alrededor",
                      pista: "Desliza hacia abajo para cancelar", buscando: true)
        }
    }

    init(etiqueta: String, simbolo: String, color: Color, titulo: String, subtitulo: String?,
         pista: String = "Toca dos veces para hablar", azimut: Float? = nil, distancia: Float? = nil,
         veLoQueBusca: Bool = false, buscando: Bool = false) {
        self.etiqueta = etiqueta; self.simbolo = simbolo; self.color = color
        self.titulo = titulo; self.subtitulo = subtitulo; self.pista = pista
        self.azimut = azimut; self.distancia = distancia
        self.veLoQueBusca = veLoQueBusca; self.buscando = buscando
    }

    /// Distancia para leer de un vistazo: «40 cm», «1,5 m».
    static func distancia(_ metros: Float) -> String {
        if metros < 1 { return "\(max(1, Int((metros * 10).rounded())) * 10) cm" }
        let decimas = Int((metros * 10).rounded())
        return "\(decimas / 10),\(decimas % 10) m"
    }
}

private extension Direccion {
    var corta: String {
        switch self {
        case .izquierda: return "A tu izquierda"
        case .delante: return "Delante"
        case .derecha: return "A tu derecha"
        case .detras: return "Detrás"
        }
    }
}

private extension String {
    var capitalizandoPrimera: String { prefix(1).uppercased() + dropFirst() }
}
