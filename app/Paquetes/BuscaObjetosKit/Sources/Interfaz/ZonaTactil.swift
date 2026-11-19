// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Zona táctil a pantalla completa (D18). Reconoce los gestos de InteraccionSinVista en cualquier
// punto, así que no hay que encontrar ningún botón y se maneja con el pulgar de la mano que sujeta
// el móvil apuntando hacia delante.
//
// Con VoiceOver se comporta como cualquier elemento, sin «uso directo» (revisión del 2026-11-19: el
// uso directo captura los gestos de VoiceOver y deja al usuario sin poder salir deslizando): el
// doble toque de VoiceOver habla, el Magic Tap habla o confirma y el rotor de acciones (deslizar
// arriba o abajo) ofrece «Lo tengo», «Cancelar», «¿Es esto?», «¿Qué hay delante?», «¿Dónde está?» y
// «Ayuda». Sin VoiceOver valen los gestos propios. Va en UIKit porque hace falta decidir qué gesto
// espera a cuál (el toque simple espera a que no sea doble) y qué toques se ignoran: los que
// empiezan en los bordes, donde se sujeta el móvil.

import Nucleo
import SwiftUI
import UIKit

struct ZonaTactil: UIViewRepresentable {
    /// Resumen del estado: es el valor que lee VoiceOver al llegar a la zona.
    let valor: String
    var etiqueta = "Zona de búsqueda"
    /// VoiceOver se coloca en ella al aparecer (pantalla principal; no en la práctica de la bienvenida).
    var enfocarAlAparecer = true
    let alGesto: (GestoSinVista) -> Void

    func makeUIView(context: Context) -> VistaZonaTactil {
        let vista = VistaZonaTactil()
        vista.alGesto = alGesto
        vista.accessibilityLabel = etiqueta
        vista.enfocarAlAparecer = enfocarAlAparecer
        return vista
    }

    func updateUIView(_ vista: VistaZonaTactil, context: Context) {
        vista.alGesto = alGesto
        vista.accessibilityValue = valor
    }
}

final class VistaZonaTactil: UIView, UIGestureRecognizerDelegate {
    var alGesto: ((GestoSinVista) -> Void)?
    var enfocarAlAparecer = true
    private let confirmacion = UIImpactFeedbackGenerator(style: .light)
    private var observadorVoiceOver: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true
        configurarGestos()
        configurarAccesibilidad()
        observadorVoiceOver = NotificationCenter.default.addObserver(
            forName: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.configurarAccesibilidad() }
        }
    }

    /// Los toques que empiezan a menos de esta distancia de los lados se ignoran: son los dedos que
    /// sujetan el móvil (pt).
    static let margenDeAgarre: CGFloat = 28

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive toque: UITouch) -> Bool {
        let x = toque.location(in: self).x
        return x >= Self.margenDeAgarre && x <= bounds.width - Self.margenDeAgarre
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
        for g in [doble, simple, dosDedos, mantener] {
            g.delegate = self
            addGestureRecognizer(g)
        }
        let direcciones: [(UISwipeGestureRecognizer.Direction, Selector)] = [
            (.up, #selector(deslizarArriba)), (.down, #selector(deslizarAbajo)),
            (.left, #selector(deslizarIzquierda)), (.right, #selector(deslizarDerecha)),
        ]
        for (direccion, accion) in direcciones {
            let deslizar = UISwipeGestureRecognizer(target: self, action: accion)
            deslizar.direction = direccion
            deslizar.delegate = self
            addGestureRecognizer(deslizar)
        }
    }

    private func configurarAccesibilidad() {
        isAccessibilityElement = true
        if accessibilityLabel == nil { accessibilityLabel = "Zona de búsqueda" }
        accessibilityHint = "Toca dos veces para decir qué buscas. Desliza hacia arriba o hacia abajo para más acciones."
        // Botón normal para VoiceOver: su activación (doble toque) es hablar. Sin «actualiza con
        // frecuencia»: la app ya anuncia los cambios y VoiceOver no debe releer el valor por su cuenta.
        accessibilityTraits = [.button]
        let acciones: [(String, GestoSinVista)] = [
            ("Hablar", .dobleToque), ("Lo tengo", .mantener), ("No es esto", .noEsEsto),
            ("Cancelar la búsqueda", .deslizarAbajo),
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

    /// Doble toque de VoiceOver sobre la zona.
    override func accessibilityActivate() -> Bool {
        emitir(.dobleToque, vibrar: false)
        return true
    }

    override func accessibilityPerformMagicTap() -> Bool {
        emitir(.magicTap, vibrar: false)
        return true
    }

    /// VoiceOver se coloca en la zona al aparecer la pantalla: es lo único que hay que usar.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, enfocarAlAparecer else { return }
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
