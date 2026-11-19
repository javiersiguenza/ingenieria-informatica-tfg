// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Zona táctil a pantalla completa (D18). Reconoce los gestos de InteraccionSinVista en cualquier
// punto, así que no hay que encontrar ningún botón y se maneja con el pulgar de la mano que sujeta
// el móvil apuntando hacia delante.
//
// Con VoiceOver es un único elemento con el rasgo «uso directo» (allowsDirectInteraction): al
// tocarla, los gestos llegan a la app tal cual y funcionan igual que sin VoiceOver. Además ofrece
// las mismas órdenes como acciones del rotor y responde al Magic Tap del sistema. Va en UIKit
// porque hace falta decidir qué gesto espera a cuál (el toque simple espera a que no sea doble).

import Nucleo
import SwiftUI
import UIKit

struct ZonaTactil: UIViewRepresentable {
    /// Resumen del estado: es el valor que lee VoiceOver al llegar a la zona.
    let valor: String
    let alGesto: (GestoSinVista) -> Void

    func makeUIView(context: Context) -> VistaZonaTactil {
        let vista = VistaZonaTactil()
        vista.alGesto = alGesto
        return vista
    }

    func updateUIView(_ vista: VistaZonaTactil, context: Context) {
        vista.alGesto = alGesto
        vista.accessibilityValue = valor
    }
}

final class VistaZonaTactil: UIView {
    var alGesto: ((GestoSinVista) -> Void)?
    private let confirmacion = UIImpactFeedbackGenerator(style: .light)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true
        configurarGestos()
        configurarAccesibilidad()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) no se usa") }

    private func configurarGestos() {
        let doble = UITapGestureRecognizer(target: self, action: #selector(dobleToque))
        doble.numberOfTapsRequired = 2
        let simple = UITapGestureRecognizer(target: self, action: #selector(toque))
        simple.require(toFail: doble)
        let dosDedos = UITapGestureRecognizer(target: self, action: #selector(magicTap))
        dosDedos.numberOfTapsRequired = 2
        dosDedos.numberOfTouchesRequired = 2
        // Mantener pulsado: más de medio segundo para no confundirlo con un toque lento.
        let mantener = UILongPressGestureRecognizer(target: self, action: #selector(mantener(_:)))
        mantener.minimumPressDuration = 0.6
        mantener.allowableMovement = 30
        for g in [doble, simple, dosDedos, mantener] { addGestureRecognizer(g) }
        let direcciones: [(UISwipeGestureRecognizer.Direction, Selector)] = [
            (.up, #selector(deslizarArriba)), (.down, #selector(deslizarAbajo)),
            (.left, #selector(deslizarIzquierda)), (.right, #selector(deslizarDerecha)),
        ]
        for (direccion, accion) in direcciones {
            let deslizar = UISwipeGestureRecognizer(target: self, action: accion)
            deslizar.direction = direccion
            addGestureRecognizer(deslizar)
        }
    }

    private func configurarAccesibilidad() {
        isAccessibilityElement = true
        accessibilityLabel = "Zona de búsqueda"
        accessibilityHint = "Uso directo. Toca dos veces para decir qué buscas. Desliza a la derecha para la ayuda."
        accessibilityTraits = [.allowsDirectInteraction, .updatesFrequently]
        let acciones: [(String, GestoSinVista)] = [
            ("Hablar", .dobleToque), ("Lo tengo", .mantener), ("Cancelar la búsqueda", .deslizarAbajo),
            ("¿Es esto?", .deslizarArriba), ("¿Qué hay delante?", .deslizarIzquierda),
            ("¿Dónde está?", .toque), ("Ayuda", .deslizarDerecha),
        ]
        accessibilityCustomActions = acciones.map { nombre, gesto in
            UIAccessibilityCustomAction(name: nombre) { [weak self] _ in
                self?.emitir(gesto, vibrar: false)
                return true
            }
        }
    }

    override func accessibilityPerformMagicTap() -> Bool {
        emitir(.magicTap, vibrar: false)
        return true
    }

    /// VoiceOver se coloca en la zona al aparecer la pantalla: es lo único que hay que usar.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            UIAccessibility.post(notification: .screenChanged, argument: self)
        }
    }

    /// Un toque ligero confirma que el gesto se ha reconocido, antes de que hable la app.
    private func emitir(_ gesto: GestoSinVista, vibrar: Bool = true) {
        if vibrar { confirmacion.impactOccurred() }
        alGesto?(gesto)
    }

    @objc private func toque() { emitir(.toque) }
    @objc private func dobleToque() { emitir(.dobleToque) }
    @objc private func magicTap() { emitir(.magicTap) }
    @objc private func mantener(_ g: UILongPressGestureRecognizer) { if g.state == .began { emitir(.mantener) } }
    @objc private func deslizarArriba() { emitir(.deslizarArriba) }
    @objc private func deslizarAbajo() { emitir(.deslizarAbajo) }
    @objc private func deslizarIzquierda() { emitir(.deslizarIzquierda) }
    @objc private func deslizarDerecha() { emitir(.deslizarDerecha) }
}
