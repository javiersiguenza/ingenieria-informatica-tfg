// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Búsqueda por voz (RF-01; D07): micrófono → texto en el dispositivo → objeto y atributos →
// consulta → coordinador. Va aparte del coordinador para no mezclar la máquina de estados de la
// búsqueda (D08–D10) con la entrada por voz; se activa con el botón «Hablar» o con el gesto Magic
// Tap de VoiceOver (doble toque con dos dedos), que funciona en cualquier punto de la pantalla.

import AudioToolbox
import Consulta
import Datos
import Foundation
import Nucleo
import Observation
import QuartzCore

@MainActor
@Observable
public final class ControladorDeVoz {
    public private(set) var escuchando = false
    /// Lo que se va oyendo, y después la última frase reconocida (se muestra en pantalla).
    public private(set) var transcripcion: String?
    /// Resultado de la última frase, para el panel de pruebas.
    public private(set) var estado = "Voz: toca dos veces la pantalla o haz Magic Tap"

    /// La interfaz lo vigila: cuando pasa a true muestra la descarga del idioma (translationTask).
    public var pedirDescargaDeIdioma = false

    @ObservationIgnored private let coordinador: CoordinadorDeBusqueda
    /// Ruta lenta (D14) para «¿es esto?» y «¿qué hay delante?»; la fija la pantalla.
    @ObservationIgnored weak var rutaLenta: ControladorDeRutaLenta?
    @ObservationIgnored private let traductor: Traductor = TraductorApple()
    /// Objeto que esperaba la descarga del idioma: se busca en cuanto termina.
    @ObservationIgnored private var pendienteDeTraducir: String?
    @ObservationIgnored private let reconocedor: ReconocedorDeVoz
    @ObservationIgnored private let extractor: ExtractorDeObjeto?

    public init(coordinador: CoordinadorDeBusqueda, reconocedor: ReconocedorDeVoz? = nil) {
        self.coordinador = coordinador
        let diccionario = coordinador.diccionarioCargado
        extractor = diccionario.map { ExtractorDeObjetoES(diccionario: $0) }
        self.reconocedor = reconocedor ?? ReconocedorDeVozSpeech(contexto: diccionario?.entradas.compactMap(\.es.first) ?? [])
    }

    /// Empieza a escuchar o, si ya escucha, lo deja.
    public func alternar() {
        if escuchando { reconocedor.cancelar(); return }
        Task { await escucharYBuscar() }
    }

    private func escucharYBuscar() async {
        guard let extractor else {
            coordinador.decir("No puedo buscar: falta el diccionario de objetos.")
            return
        }
        escuchando = true
        transcripcion = nil
        coordinador.pausarVoz(true)
        AudioServicesPlaySystemSound(1113)  // tono de inicio de grabación del sistema: «te escucho»
        let inicio = CACurrentMediaTime()
        defer {
            escuchando = false
            coordinador.pausarVoz(false)
        }
        do {
            let frase = try await reconocedor.escuchar { [weak self] parcial in self?.transcripcion = parcial }
            AudioServicesPlaySystemSound(1114)
            transcripcion = frase
            let msVoz = (CACurrentMediaTime() - inicio) * 1000
            let t0 = CACurrentMediaTime()
            let intencion = extractor.interpretar(frase)
            let msExtraccion = (CACurrentMediaTime() - t0) * 1000
            coordinador.pausarVoz(false)
            await ejecutar(intencion)
            print(String(format: "[voz] «%@» → %@ (escucha %.0f ms, extracción %.2f ms)", frase, "\(intencion)", msVoz, msExtraccion))
        } catch is CancellationError {
            estado = "Voz: cancelada"
        } catch {
            AudioServicesPlaySystemSound(1114)
            coordinador.pausarVoz(false)
            let texto = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            estado = "Voz: \(texto)"
            coordinador.decir(texto)
        }
    }

    private func ejecutar(_ intencion: IntencionDeVoz) async {
        let (accion, aclaracion) = PlanificadorDeVoz.accion(para: intencion, codificadorListo: coordinador.codificadorListo)
        switch accion {
        case .cancelar:
            coordinador.cancelar()
            coordinador.decir("Búsqueda cancelada")
            estado = "Voz: cancelar"
        case .verificar, .describir:
            guard let rutaLenta, rutaLenta.disponible else {
                coordinador.decir("La comprobación con el modelo de visión no está instalada en esta versión.")
                estado = "Voz: ruta lenta no disponible"
                break
            }
            if accion == .verificar { rutaLenta.verificar() } else { rutaLenta.describir() }
            estado = accion == .verificar ? "Voz: ¿es esto?" : "Voz: ¿qué hay delante?"
        case .confirmar:
            if coordinador.estado == .reposo {
                coordinador.decir("No hay ninguna búsqueda en marcha.")
            } else {
                coordinador.confirmarEncontrado()
            }
            estado = "Voz: lo tengo"
        case .rechazar:
            if coordinador.estado == .reposo {
                coordinador.decir("No hay ninguna búsqueda en marcha.")
            } else {
                coordinador.rechazarObjetoActual()
            }
            estado = "Voz: no es esto"
        case .negar:
            if coordinador.preguntaPendiente {
                coordinador.negarEncontrado()
            } else {
                coordinador.decir(coordinador.estado == .reposo ? "No hay ninguna búsqueda en marcha." : "Sigo buscando")
            }
            estado = "Voz: no"
        case .responder(let texto):
            coordinador.decir(texto)
            estado = "Voz: \(texto)"
        case .buscarEnDiccionario(let nombre, let dicho):
            guard var consulta = coordinador.diccionarioCargado?.consulta(para: nombre) else { return }
            consulta.nombre = dicho
            coordinador.iniciar(consulta)
            estado = "Voz: «\(dicho)» → \(consulta.textoIngles) (diccionario)"
        case .traducirYBuscar(let frase):
            await traducirYBuscar(frase)
        case .buscarConAtributos(let ingles, let base, let dicho):
            guard let referencia = coordinador.diccionarioCargado?.consulta(para: base) else { return }
            let codificador = coordinador.codificadorActual
            do {
                let t0 = CACurrentMediaTime()
                // La inferencia es síncrona: fuera del hilo principal.
                var consulta = try await Task.detached(priority: .userInitiated) {
                    try await codificador.consulta(para: ingles, nombre: dicho)
                }.value
                // Mismo objeto físico: se conservan su tamaño y su umbral (PROVISIONAL hasta D04).
                consulta.rangoTamano = referencia.rangoTamano
                consulta.umbral = referencia.umbral
                consulta.conAtributos = true
                let msCodificador = (CACurrentMediaTime() - t0) * 1000
                coordinador.iniciar(consulta, preparacion: [.codificador: msCodificador])
                estado = String(format: "Voz: «%@» → %@ (codificador, %.0f ms)", dicho, ingles, msCodificador)
            } catch {
                coordinador.iniciar(referencia)
                estado = "Voz: no se pudo calcular «\(ingles)»; busco \(base)"
            }
        }
        if let aclaracion { coordinador.decir(aclaracion, encolar: true) }
    }

    /// Objeto fuera del diccionario: traducción en el dispositivo (D06) + codificador de respaldo (D05).
    private func traducirYBuscar(_ frase: String) async {
        let t0 = CACurrentMediaTime()
        let ingles: String
        do {
            ingles = try await traductor.traducir(frase)
        } catch TraductorApple.Error.idiomaNoDescargado {
            pendienteDeTraducir = frase
            pedirDescargaDeIdioma = true
            let texto = TraductorApple.Error.idiomaNoDescargado.errorDescription ?? ""
            coordinador.decir(texto + " Acepta la descarga en la pantalla.")
            estado = "Voz: «\(frase)» espera la descarga del idioma inglés"
            return
        } catch {
            let texto = (error as? LocalizedError)?.errorDescription ?? "No he podido traducir \(frase)."
            coordinador.decir(texto)
            estado = "Voz: «\(frase)» sin traducir (\(error))"
            return
        }
        let msTraduccion = (CACurrentMediaTime() - t0) * 1000
        let codificador = coordinador.codificadorActual
        do {
            let t1 = CACurrentMediaTime()
            let consulta = try await Task.detached(priority: .userInitiated) {
                try await codificador.consulta(para: ingles, nombre: frase)
            }.value
            let msCodificador = (CACurrentMediaTime() - t1) * 1000
            coordinador.iniciar(consulta, preparacion: [.traduccion: msTraduccion, .codificador: msCodificador])
            estado = String(format: "Voz: «%@» → %@ (traducción %.0f ms, codificador %.0f ms; umbral provisional, sin filtro de tamaño)",
                            frase, ingles, msTraduccion, msCodificador)
        } catch {
            coordinador.decir("No he podido preparar la búsqueda de \(frase).")
            estado = "Voz: no se pudo calcular «\(ingles)» (\(error))"
        }
    }

    /// La interfaz avisa de cómo acabó la descarga del idioma; si salió bien, se busca lo pendiente.
    public func descargaDeIdiomaTerminada(_ correcta: Bool) {
        pedirDescargaDeIdioma = false
        guard let frase = pendienteDeTraducir else { return }
        pendienteDeTraducir = nil
        if correcta {
            Task { await traducirYBuscar(frase) }
        } else {
            coordinador.decir("No se ha descargado la traducción. Puedes pedir un objeto que ya conozca.")
            estado = "Voz: descarga del idioma cancelada o fallida"
        }
    }
}
