// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Búsqueda por voz (RF-01; D07): micrófono → texto en el dispositivo → objeto y atributos →
// consulta → coordinador. Va aparte del coordinador para no mezclar la máquina de estados de la
// búsqueda (D08–D10) con la entrada por voz; se activa con el botón «Hablar» o con el gesto Magic
// Tap de VoiceOver (doble toque con dos dedos), que funciona en cualquier punto de la pantalla.

import AudioToolbox
import Consulta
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
    public private(set) var estado = "Voz: pulsa «Hablar» o haz Magic Tap"

    @ObservationIgnored private let coordinador: CoordinadorDeBusqueda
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
        case .responder(let texto):
            coordinador.decir(texto)
            estado = "Voz: \(texto)"
        case .buscarEnDiccionario(let nombre, let dicho):
            guard var consulta = coordinador.diccionarioCargado?.consulta(para: nombre) else { return }
            consulta.nombre = dicho
            coordinador.iniciar(consulta)
            estado = "Voz: «\(dicho)» → \(consulta.textoIngles) (diccionario)"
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
                coordinador.iniciar(consulta)
                estado = String(format: "Voz: «%@» → %@ (codificador, %.0f ms)", dicho, ingles, (CACurrentMediaTime() - t0) * 1000)
            } catch {
                coordinador.iniciar(referencia)
                estado = "Voz: no se pudo calcular «\(ingles)»; busco \(base)"
            }
        }
        if let aclaracion { coordinador.decir(aclaracion, encolar: true) }
    }
}
