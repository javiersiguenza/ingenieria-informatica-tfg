// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Ajustes del usuario (D18): se guardan en el teléfono, se aplican al coordinador y, si hay cuenta,
// las tres preferencias sincronizables (velocidad de la voz, intensidad de la vibración y sonido de
// guiado, RF-19) se suben a ella. Avisos por voz y modo de pruebas son solo de este teléfono.

import Datos
import Foundation
import Observation

@MainActor
@Observable
public final class AjustesDeLaApp {
    enum Clave {
        static let velocidad = "ajustes.velocidadVoz"
        static let intensidad = "ajustes.intensidadHaptica"
        static let sonido = "ajustes.guiaSonora"
        static let voz = "ajustes.vozActiva"
        static let pruebas = "ajustes.modoDePruebas"
        static let bienvenida = "ajustes.bienvenidaCompletada"
        static let comprobacion = "ajustes.comprobacionAutomatica"
        static let comprobacionElegida = "ajustes.comprobacionAutomatica.elegida"
    }

    public var velocidadVoz: Double { didSet { guardarYAplicar(sincronizable: true) } }
    public var intensidadHaptica: Double { didSet { guardarYAplicar(sincronizable: true) } }
    public var guiaSonora: Bool { didSet { guardarYAplicar(sincronizable: true) } }
    public var vozActiva: Bool { didSet { guardarYAplicar(sincronizable: false) } }
    /// Comprobar con el modelo de visión cada sitio donde se localiza el objeto (solo este teléfono).
    public var comprobacionAutomatica: Bool {
        didSet {
            // Cambiarla en Ajustes la fija: el valor por defecto del servidor ya no la mueve (A08).
            if !aplicandoPorDefecto { preferencias.set(true, forKey: Clave.comprobacionElegida) }
            guardarYAplicar(sincronizable: false)
        }
    }
    /// Panel de diagnóstico, selector de objetos y caja del detector (para el desarrollador).
    public var modoDePruebas: Bool { didSet { preferencias.set(modoDePruebas, forKey: Clave.pruebas) } }
    /// La bienvenida por pasos ya se completó una vez (después solo vuelve el paso de la cuenta).
    public var bienvenidaCompletada: Bool { didSet { preferencias.set(bienvenidaCompletada, forKey: Clave.bienvenida) } }

    @ObservationIgnored private let preferencias: UserDefaults
    @ObservationIgnored private weak var coordinador: CoordinadorDeBusqueda?
    @ObservationIgnored private weak var cuenta: GestorDeCuenta?
    /// Mientras se aplican las preferencias que llegan de la cuenta no se vuelven a subir.
    @ObservationIgnored private var aplicandoRemotas = false
    /// Mientras se aplica el valor por defecto de la configuración remota no cuenta como elección.
    @ObservationIgnored private var aplicandoPorDefecto = false

    public init(preferencias: UserDefaults = .standard) {
        self.preferencias = preferencias
        let fabrica = PreferenciasDeUsuario.deFabrica
        velocidadVoz = preferencias.object(forKey: Clave.velocidad) as? Double ?? fabrica.velocidadVoz
        intensidadHaptica = preferencias.object(forKey: Clave.intensidad) as? Double ?? fabrica.intensidadHaptica
        guiaSonora = preferencias.object(forKey: Clave.sonido) as? Bool ?? fabrica.guiaSonora
        vozActiva = preferencias.object(forKey: Clave.voz) as? Bool ?? true
        let comprobacionGuardada = preferencias.object(forKey: Clave.comprobacion) as? Bool
        comprobacionAutomatica = comprobacionGuardada ?? true
        // Versiones anteriores no anotaban la elección: tenerla desactivada solo pudo ser decisión
        // de quien usa la app (el valor de fábrica es activada).
        if comprobacionGuardada == false, preferencias.object(forKey: Clave.comprobacionElegida) == nil {
            preferencias.set(true, forKey: Clave.comprobacionElegida)
        }
        modoDePruebas = preferencias.bool(forKey: Clave.pruebas)
        bienvenidaCompletada = preferencias.bool(forKey: Clave.bienvenida)
    }

    /// Las tres preferencias que viajan a la cuenta.
    public var sincronizables: PreferenciasDeUsuario {
        PreferenciasDeUsuario(velocidadVoz: velocidadVoz, intensidadHaptica: intensidadHaptica, guiaSonora: guiaSonora)
    }

    /// Une los ajustes con el coordinador y la cuenta y aplica los valores guardados.
    public func conectar(coordinador: CoordinadorDeBusqueda, cuenta: GestorDeCuenta) {
        self.coordinador = coordinador
        self.cuenta = cuenta
        cuenta.preferenciasLocales = { [weak self] in self?.sincronizables ?? .deFabrica }
        cuenta.alRecibirPreferencias = { [weak self] remotas in self?.aplicarRemotas(remotas) }
        aplicar()
    }

    func aplicarRemotas(_ p: PreferenciasDeUsuario) {
        aplicandoRemotas = true
        defer { aplicandoRemotas = false }
        velocidadVoz = p.velocidadVoz
        intensidadHaptica = p.intensidadHaptica
        guiaSonora = p.guiaSonora
    }

    /// La comprobación automática se ha elegido en Ajustes (y no la mueve la configuración remota).
    public var comprobacionElegida: Bool { preferencias.bool(forKey: Clave.comprobacionElegida) }

    /// Valor por defecto que llega con la configuración remota (A08): solo se aplica mientras no
    /// se haya elegido en Ajustes.
    public func aplicarPorDefecto(comprobacion: Bool) {
        guard !comprobacionElegida, comprobacionAutomatica != comprobacion else { return }
        // Se anota que no es una elección: en el siguiente arranque no se confunde con una.
        preferencias.set(false, forKey: Clave.comprobacionElegida)
        aplicandoPorDefecto = true
        defer { aplicandoPorDefecto = false }
        comprobacionAutomatica = comprobacion
    }

    private func guardarYAplicar(sincronizable: Bool) {
        preferencias.set(velocidadVoz, forKey: Clave.velocidad)
        preferencias.set(intensidadHaptica, forKey: Clave.intensidad)
        preferencias.set(guiaSonora, forKey: Clave.sonido)
        preferencias.set(vozActiva, forKey: Clave.voz)
        preferencias.set(comprobacionAutomatica, forKey: Clave.comprobacion)
        aplicar()
        if sincronizable, !aplicandoRemotas { cuenta?.preferenciasCambiadas() }
    }

    private func aplicar() {
        guard let coordinador else { return }
        coordinador.velocidadVoz = velocidadVoz
        coordinador.intensidadHaptica = intensidadHaptica
        coordinador.sonidoActivo = guiaSonora
        coordinador.vozActiva = vozActiva
        coordinador.verificacionAutomatica = comprobacionAutomatica
    }

    /// Velocidad de la voz en palabras (valor de accesibilidad del deslizador).
    public static func textoDeVelocidad(_ v: Double) -> String {
        switch v {
        case ..<0.3: return "lenta"
        case 0.7...: return "rápida"
        default: return "normal"
        }
    }

    public static func textoDeIntensidad(_ v: Double) -> String {
        switch v {
        case ..<0.3: return "suave"
        case 0.7...: return "fuerte"
        default: return "media"
        }
    }
}
