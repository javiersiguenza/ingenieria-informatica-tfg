// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Ruta lenta bajo demanda (RF-07, AD-10; D14): «¿es esto?» comprueba con un modelo de visión y
// lenguaje si lo que el detector señala (o, sin detección, lo que hay delante del móvil) es lo
// que se busca; «¿qué hay delante?» lo describe en una frase. Se pide con los botones de la
// pantalla o por voz. Mientras el modelo responde el detector y el guiado se pausan; el aviso de
// obstáculos no. Todo ocurre en el teléfono: la imagen no se guarda ni se envía, y en las métricas
// solo queda el veredicto y el tiempo.

import ARKit
import Consulta
import CoreImage
import Foundation
import Nucleo
import Observation
import simd
import Verificacion

@MainActor
@Observable
public final class ControladorDeRutaLenta {
    public private(set) var ocupado = false
    /// Última pregunta, respuesta y tiempos (panel de pruebas).
    public private(set) var estado: String
    public var disponible: Bool { verificador != nil }

    @ObservationIgnored private let coordinador: CoordinadorDeBusqueda
    @ObservationIgnored private let verificador: VerificadorVisual?
    @ObservationIgnored private let traductor = TraductorApple.alEspanol
    @ObservationIgnored private var modeloCargado = false
    private static let contexto = CIContext()

    public init(coordinador: CoordinadorDeBusqueda, verificador: VerificadorVisual?) {
        self.coordinador = coordinador
        self.verificador = verificador
        estado = verificador.map { "Ruta lenta: \($0.nombreModelo), se carga al primer uso" }
            ?? "Ruta lenta: modelo no incluido en la app"
    }

    /// «¿Es esto?» sobre el objeto que se busca.
    public func verificar() {
        guard let consulta = coordinador.consulta else {
            coordinador.decir("Primero dime qué buscas.")
            return
        }
        let deteccion = coordinador.deteccion
        let pregunta = PreguntaVisual.verificacion(objetoIngles: consulta.textoIngles, hayDeteccion: deteccion != nil)
        preguntar(pregunta, region: { PreguntaVisual.region(para: deteccion, aspecto: $0) },
                  maxTokens: PreguntaVisual.tokensVerificacion) { [weak self] respuesta in
            guard let self else { return }
            let veredicto = PreguntaVisual.veredicto(de: respuesta.texto)
            self.coordinador.decir(PreguntaVisual.frase(veredicto, hayDeteccion: deteccion != nil))
            self.coordinador.registrarVerificacionVisual(veredicto, conDeteccion: deteccion != nil,
                                                         milisegundos: respuesta.milisegundos)
            self.estado = Self.resumen("«\(consulta.textoIngles)?» → \(respuesta.texto) (\(veredicto.rawValue))", respuesta)
        }
    }

    /// Comprobación automática del sitio recién localizado (2026-11-19): la misma pregunta que
    /// «¿es esto?», sin que el usuario la pida. El veredicto lo trata el coordinador (aparta el sitio
    /// si es «no»); si el modelo falla, se guía igual.
    public func comprobarAutomaticamente(punto: SIMD3<Float>) {
        guard let consulta = coordinador.consulta, let deteccion = coordinador.deteccion, !ocupado else {
            coordinador.resultadoComprobacion(nil, punto: punto)
            return
        }
        let pregunta = PreguntaVisual.verificacion(objetoIngles: consulta.textoIngles, hayDeteccion: true)
        preguntar(pregunta, region: { PreguntaVisual.region(para: deteccion, aspecto: $0) },
                  maxTokens: PreguntaVisual.tokensVerificacion,
                  aviso: modeloCargado ? nil : "Preparo el modelo; la primera vez tarda unos segundos.",
                  alFallar: { [weak self] in self?.coordinador.resultadoComprobacion(nil, punto: punto) }) { [weak self] respuesta in
            guard let self else { return }
            let veredicto = PreguntaVisual.veredicto(de: respuesta.texto)
            self.coordinador.registrarVerificacionVisual(veredicto, conDeteccion: true, milisegundos: respuesta.milisegundos)
            self.coordinador.resultadoComprobacion(veredicto, punto: punto)
            self.estado = Self.resumen("Automática «\(consulta.textoIngles)?» → \(respuesta.texto) (\(veredicto.rawValue))", respuesta)
        }
    }

    /// «¿Qué hay delante?»: descripción en inglés, traducida al español en el dispositivo.
    public func describir() {
        preguntar(PreguntaVisual.descripcion, region: { _ in .completa },
                  maxTokens: PreguntaVisual.tokensDescripcion) { [weak self] respuesta in
            guard let self else { return }
            let ingles = respuesta.texto
            do {
                let espanol = try await self.traductor.traducirFrase(ingles)
                self.coordinador.decir(espanol)
                self.estado = Self.resumen("Descripción: \(ingles) → \(espanol)", respuesta)
            } catch {
                self.coordinador.decir("No he podido traducir la descripción al español.")
                self.estado = Self.resumen("Descripción sin traducir (\(error)): \(ingles)", respuesta)
            }
        }
    }

    /// El sistema avisa de falta de memoria o la app pasa a segundo plano: se suelta el modelo.
    public func liberar() {
        guard let verificador, !ocupado, modeloCargado else { return }
        modeloCargado = false
        estado = "Ruta lenta: modelo liberado (se vuelve a cargar al preguntar)"
        Task { await verificador.liberar() }
    }

    /// Medición en el dispositivo (argumento de arranque `-MedirRutaLenta N`): N preguntas de sí o
    /// no y una descripción sobre el fotograma actual, sin búsqueda ni voz. Escribe en la consola la
    /// carga del modelo, la latencia de cada pregunta y la memoria del proceso (la que vigila iOS).
    public func medir(repeticiones: Int) async {
        guard let verificador else { print("[medida ruta lenta] sin modelo en la app"); return }
        // Espera a que ARKit entregue fotogramas.
        for _ in 0..<50 where coordinador.sesionAR?.currentFrame == nil { try? await Task.sleep(for: .milliseconds(200)) }
        guard let frame = coordinador.sesionAR?.currentFrame else { print("[medida ruta lenta] sin cámara"); return }
        let vertical = CIImage(cvPixelBuffer: frame.capturedImage).oriented(.right)
        let recorte = Self.recortar(vertical, PreguntaVisual.centro)
        guard let copia = Self.contexto.createCGImage(recorte, from: recorte.extent) else { return }
        let centro = CIImage(cgImage: copia)
        guard let todo = Self.contexto.createCGImage(vertical, from: vertical.extent) else { return }
        let completa = CIImage(cgImage: todo)
        let memoriaInicial = VerificadorMLX.memoriaDelProcesoMB()
        print(String(format: "[medida ruta lenta] modelo %@ · memoria del proceso antes: %.0f MB · disponible: %.0f MB",
                     verificador.nombreModelo, memoriaInicial, VerificadorMLX.memoriaDisponibleMB()))
        var tiempos: [Double] = []
        do {
            for i in 0..<repeticiones {
                let r = try await verificador.preguntar(PreguntaVisual.verificacion(objetoIngles: "mouse", hayDeteccion: false),
                                                        imagen: centro, maxTokens: PreguntaVisual.tokensVerificacion)
                if i > 0 || r.msCarga == 0 { tiempos.append(r.milisegundos) }
                print(String(format: "[medida ruta lenta] sí/no %d: «%@» %.0f ms · carga %.0f ms · proceso %.0f MB · pico MLX %.0f MB · disponible %.0f MB",
                             i + 1, r.texto, r.milisegundos, r.msCarga, r.mbProceso, r.mbPicoMLX, VerificadorMLX.memoriaDisponibleMB()))
                if r.msCarga > 0 { modeloCargado = true; tiempos.append(r.milisegundos) }
            }
            let d = try await verificador.preguntar(PreguntaVisual.descripcion, imagen: completa,
                                                    maxTokens: PreguntaVisual.tokensDescripcion)
            print(String(format: "[medida ruta lenta] descripción: «%@» %.0f ms · proceso %.0f MB · pico MLX %.0f MB",
                         d.texto, d.milisegundos, d.mbProceso, d.mbPicoMLX))
            // ¿Cuánto cuesta volver a cargarlo tras liberarlo? (decide si se puede precalentar y soltar)
            await verificador.liberar()
            let memoriaLiberado = VerificadorMLX.memoriaDelProcesoMB()
            let otra = try await verificador.preguntar(PreguntaVisual.verificacion(objetoIngles: "mouse", hayDeteccion: false),
                                                       imagen: centro, maxTokens: PreguntaVisual.tokensVerificacion)
            print(String(format: "[medida ruta lenta] tras liberar (proceso %.0f MB): «%@» %.0f ms · carga %.0f ms · proceso %.0f MB",
                         memoriaLiberado, otra.texto, otra.milisegundos, otra.msCarga, otra.mbProceso))
            let orden = tiempos.sorted()
            let mediana = orden.isEmpty ? 0 : orden[orden.count / 2]
            estado = String(format: "Ruta lenta (medida): sí/no mediana %.0f ms, máx %.0f ms (n = %d) · descripción %.0f ms · proceso %.0f MB",
                            mediana, orden.last ?? 0, orden.count, d.milisegundos, d.mbProceso)
            print("[medida ruta lenta] FIN " + estado)
        } catch {
            print("[medida ruta lenta] error: \(error)")
            estado = "Ruta lenta (medida): error \(error)"
        }
    }

    // MARK: - Interno

    /// - Parameters:
    ///   - aviso: lo que se dice al empezar; por defecto «Un momento» (nil en la comprobación
    ///     automática, que ya lo anuncia el coordinador, salvo al cargar el modelo).
    ///   - alFallar: se llama si no se puede preguntar o el modelo falla.
    private func preguntar(_ pregunta: String, region: (Double) -> RegionNormalizada, maxTokens: Int,
                           aviso: String? = "", alFallar: (() -> Void)? = nil,
                           responder: @escaping (RespuestaVisual) async -> Void) {
        guard let verificador else {
            if let alFallar { alFallar() } else {
                coordinador.decir("La comprobación con el modelo de visión no está instalada en esta versión.")
            }
            return
        }
        guard !ocupado else { alFallar?(); return }
        guard let frame = coordinador.sesionAR?.currentFrame else {
            if let alFallar { alFallar() } else { coordinador.decir("La cámara aún no está lista.") }
            return
        }
        let vertical = CIImage(cvPixelBuffer: frame.capturedImage).oriented(.right)
        // Se copia el recorte para no retener el búfer de la cámara mientras responde el modelo
        // (ARKit se queda sin búferes si la app guarda fotogramas).
        let recorte = Self.recortar(vertical, region(vertical.extent.width / vertical.extent.height))
        guard let copia = Self.contexto.createCGImage(recorte, from: recorte.extent) else {
            if let alFallar { alFallar() } else { coordinador.decir("No he podido tomar la imagen.") }
            return
        }
        let imagen = CIImage(cgImage: copia)
        ocupado = true
        coordinador.entrarEnVerificacion()
        if aviso == "" {
            coordinador.decir(modeloCargado ? "Un momento." : "Un momento, preparo el modelo.")
        } else if let aviso {
            coordinador.decir(aviso, encolar: true)
        }
        estado = "Ruta lenta: preguntando…"
        Task { [weak self] in
            defer {
                self?.ocupado = false
                self?.coordinador.salirDeVerificacion()
            }
            do {
                let respuesta = try await verificador.preguntar(pregunta, imagen: imagen, maxTokens: maxTokens)
                self?.modeloCargado = true
                print("[ruta lenta] \(pregunta) → \(respuesta.texto) (\(Int(respuesta.milisegundos)) ms, carga \(Int(respuesta.msCarga)) ms, proceso \(Int(respuesta.mbProceso)) MB, pico MLX \(Int(respuesta.mbPicoMLX)) MB)")
                await responder(respuesta)
            } catch {
                if let alFallar { alFallar() } else { self?.coordinador.decir("No he podido comprobarlo.") }
                self?.estado = "Ruta lenta: error (\(error))"
            }
        }
    }

    /// Recorta la región (coordenadas normalizadas, origen arriba a la izquierda) de la imagen vertical.
    static func recortar(_ imagen: CIImage, _ region: RegionNormalizada) -> CIImage {
        let e = imagen.extent
        let p = region.enPixelesCoreImage(ancho: e.width, alto: e.height)
        let rect = CGRect(x: e.minX + p.x, y: e.minY + p.y, width: p.ancho, height: p.alto).integral.intersection(e)
        return imagen.cropped(to: rect).transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
    }

    private static func resumen(_ texto: String, _ r: RespuestaVisual) -> String {
        var s = String(format: "Ruta lenta: %@\n%.0f ms", texto, r.milisegundos)
        if r.msCarga > 0 { s += String(format: " · carga %.1f s", r.msCarga / 1000) }
        s += String(format: " · proceso %.0f MB · pico MLX %.0f MB", r.mbProceso, r.mbPicoMLX)
        return s
    }
}
