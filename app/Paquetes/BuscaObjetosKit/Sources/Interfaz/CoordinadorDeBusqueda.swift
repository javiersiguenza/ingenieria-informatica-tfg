// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Une los módulos: sesión AR → monitor de obstáculos y detector → árbitro → háptica y voz. La máquina
// de estados completa de la búsqueda (figura A6) se implementa con D07 (voz) y D08–D10 (guiado);
// por ahora: reposo → buscando ⇄ guiando, con el objeto elegido en un selector o escrito en inglés
// (modo de pruebas; el texto libre usa el codificador de respaldo, D05).

import ARKit
import Consulta
import Datos
import Guiado
import Nucleo
import Observation
import Percepcion
import Seguridad

@MainActor
@Observable
public final class CoordinadorDeBusqueda {
    public private(set) var estado: EstadoBusqueda = .reposo
    public private(set) var obstaculo = EstadoObstaculo()
    public private(set) var deteccion: Deteccion?
    public private(set) var consulta: ConsultaDeObjeto?
    public private(set) var msAnalisisObstaculos: Double = 0
    /// Diagnóstico del detector (se muestra en pantalla mientras se calibra).
    public private(set) var diagnostico = DiagnosticoDetector()
    /// Tamaño de la imagen en vertical (para dibujar la caja sobre la cámara).
    public private(set) var tamanoImagen = CGSize(width: 1440, height: 1920)
    /// Objetos del diccionario que se pueden buscar (primer nombre de cada entrada).
    public let objetos: [String]
    /// Los mismos objetos agrupados por categoría, para el selector.
    public let grupos: [GrupoDeObjetos]
    public var detectorDisponible: Bool { !(detector is DetectorNoDisponible) }
    public var vozActiva = true {
        didSet { arbitro.vozActiva = vozActiva }
    }
    public var errorSoporte: String? { sesion.errorSoporte }
    /// Estado del codificador de texto de respaldo (carga, autocomprobación y último tiempo).
    public private(set) var estadoCodificador = "Codificador de texto: no incluido en la app"
    public private(set) var codificadorListo = false

    @ObservationIgnored let sesion = SesionAR()
    @ObservationIgnored private let monitor = MonitorDeObstaculos()
    @ObservationIgnored private let detector: DetectorDeObjetos
    @ObservationIgnored private let diccionario: DiccionarioDeConsultas?
    @ObservationIgnored private var codificador: CodificadorConDiccionario
    @ObservationIgnored private var marcasDetector: [CFTimeInterval] = []
    @ObservationIgnored private let metricas: RegistroDeMetricas
    @ObservationIgnored private var arbitro = ArbitroDeSalida()
    @ObservationIgnored private let haptica = GuiaHaptica()
    @ObservationIgnored private let locutor = Locutor()

    @ObservationIgnored private let intervaloAnalisis: TimeInterval = 0.1
    @ObservationIgnored private var ultimoAnalisis: TimeInterval = 0
    @ObservationIgnored private var detectorOcupado = false

    public init(detector: DetectorDeObjetos, diccionario: DiccionarioDeConsultas?,
                urlCodificador: URL? = nil, metricas: RegistroDeMetricas = RegistroDeMetricasNulo()) {
        self.detector = detector
        self.diccionario = diccionario
        self.metricas = metricas
        codificador = CodificadorConDiccionario(diccionario: diccionario, respaldo: nil)
        objetos = diccionario?.entradas.compactMap(\.es.first) ?? []
        grupos = diccionario?.grupos ?? []
        sesion.alCambiarAnclas { [weak self] anclas in self?.monitor.actualizarSuelo(con: anclas) }
        sesion.alRecibirFotograma { [weak self] frame in self?.procesar(frame) }
        if let urlCodificador { cargarCodificador(urlCodificador) }
    }

    /// Carga el codificador (65 MB) en segundo plano para no retrasar el arranque y comprueba en el
    /// propio dispositivo que tokenizador + modelo reproducen los vectores del diccionario.
    private func cargarCodificador(_ url: URL) {
        estadoCodificador = "Codificador de texto: cargando…"
        let referencias = ["gafas", "llaves", "cartera", "paraguas", "raton"]
            .compactMap { diccionario?.entrada(para: $0) }
        Task.detached(priority: .utility) { [weak self] in
            let inicio = CACurrentMediaTime()
            do {
                let modelo = try CodificadorMobileCLIP(url: url, tokenizador: TokenizadorCLIP())
                let msCarga = (CACurrentMediaTime() - inicio) * 1000
                var cosenos: [Float] = [], tiempos: [Double] = []
                for e in referencias {
                    let t0 = CACurrentMediaTime()
                    cosenos.append(VectorDeTexto.coseno(try modelo.vector(para: e.en), e.vector))
                    tiempos.append((CACurrentMediaTime() - t0) * 1000)
                }
                // La primera inferencia incluye la preparación del Neural Engine: se informa aparte.
                let texto = String(format: "Codificador de texto: listo (carga %.1f s; 1.ª inferencia %.0f ms, después %.1f ms; coseno mín. con el diccionario %.4f)",
                                   msCarga / 1000, tiempos.first ?? 0, tiempos.dropFirst().min() ?? 0, cosenos.min() ?? 0)
                await self?.codificadorCargado(modelo, estado: texto)
            } catch {
                await self?.codificadorCargado(nil, estado: "Codificador de texto: error al cargar (\(error))")
            }
        }
    }

    private func codificadorCargado(_ modelo: CodificadorMobileCLIP?, estado: String) {
        codificador = CodificadorConDiccionario(diccionario: diccionario, respaldo: modelo)
        codificadorListo = modelo != nil
        estadoCodificador = estado
        print("[codificador] \(estado)")  // visible en la consola de Xcode / devicectl --console
    }

    /// Arranca la cámara y la háptica con la sesión de la vista AR.
    func arrancar(_ session: ARSession) {
        sesion.arrancar(session)
        haptica.iniciar()
    }

    func detener() {
        haptica.detener()
        sesion.pausar()
    }

    // MARK: - Búsqueda

    public func buscar(_ nombre: String) {
        guard let consulta = diccionario?.consulta(para: nombre) else { return }
        iniciar(consulta)
    }

    /// Búsqueda por texto en inglés (modo de pruebas hasta D06/D07): si no está en el diccionario,
    /// el vector lo calcula el codificador de respaldo.
    public func buscarTexto(_ ingles: String) {
        let codificador = self.codificador
        Task { [weak self] in
            let inicio = CACurrentMediaTime()
            do {
                // La inferencia es síncrona: fuera del hilo principal.
                let consulta = try await Task.detached(priority: .userInitiated) {
                    try await codificador.consulta(para: ingles, nombre: ingles)
                }.value
                let ms = (CACurrentMediaTime() - inicio) * 1000
                self?.metricas.registrarLatencia(etapa: "codificador", milisegundos: ms)
                self?.estadoCodificador = String(format: "Codificador de texto: «%@» en %.1f ms (%@)", ingles, ms,
                                                 self?.diccionario?.entrada(ingles: ingles) != nil ? "diccionario" : "modelo")
                self?.iniciar(consulta)
            } catch {
                self?.estadoCodificador = "Codificador de texto: no se pudo calcular «\(ingles)» (\(error))"
            }
        }
    }

    private func iniciar(_ consulta: ConsultaDeObjeto) {
        let nombre = consulta.nombre
        if estado != .reposo { metricas.finalizarSesion(resultado: .cancelado, ahora: Date()) }
        self.consulta = consulta
        detector.fijar(consulta)
        arbitro.reiniciarGuiado()
        deteccion = nil
        estado = .buscando
        metricas.iniciarSesion(objeto: consulta.textoIngles, ahora: Date())
        locutor.decir(MensajeHablado("Buscando \(nombre)", urgente: true))
    }

    public func cancelar() {
        guard estado != .reposo else { return }
        metricas.finalizarSesion(resultado: .cancelado, ahora: Date())
        estado = .reposo
        consulta = nil
        deteccion = nil
        diagnostico = DiagnosticoDetector()
        arbitro.reiniciarGuiado()
        haptica.aplicar(arbitro.haptica(Date()))
    }

    // MARK: - Bucle por fotograma

    private func procesar(_ frame: ARFrame) {
        analizarObstaculos(frame)
        buscarObjeto(frame)
    }

    private func analizarObstaculos(_ frame: ARFrame) {
        guard frame.timestamp - ultimoAnalisis >= intervaloAnalisis, let session = sesion.session else { return }
        ultimoAnalisis = frame.timestamp
        let inicio = CACurrentMediaTime()
        let nuevo = monitor.analizar(frame, session: session)
        msAnalisisObstaculos = (CACurrentMediaTime() - inicio) * 1000
        metricas.registrarLatencia(etapa: "obstaculos", milisegundos: msAnalisisObstaculos)
        guard nuevo != obstaculo else { return }
        let anterior = obstaculo
        obstaculo = nuevo
        aplicar(arbitro.alCambiarObstaculo(de: anterior, a: nuevo))
        if nuevo.nivel != anterior.nivel { metricas.registrarAviso(nivel: nuevo.nivel) }
    }

    /// Solo se pasa el fotograma al detector mientras se busca y si está libre (descarta, no encola: AD-06).
    private func buscarObjeto(_ frame: ARFrame) {
        guard [.buscando, .candidato, .guiando, .fueraDeEncuadre, .inspeccion].contains(estado),
              let consulta, !detectorOcupado else { return }
        detectorOcupado = true
        let resolucion = frame.camera.imageResolution
        tamanoImagen = CGSize(width: resolucion.height, height: resolucion.width)
        Task { [weak self, detector] in
            let resultado = await detector.detectar(en: frame)
            self?.alDetectar(resultado, consulta: consulta)
        }
    }

    private func alDetectar(_ resultado: ResultadoDeteccion, consulta: ConsultaDeObjeto) {
        detectorOcupado = false
        // La consulta pudo cambiar o cancelarse mientras el detector trabajaba.
        guard consulta == self.consulta, estado != .reposo else { return }
        let ahora = CACurrentMediaTime()
        marcasDetector.append(ahora)
        marcasDetector.removeAll { ahora - $0 > 1 }
        diagnostico = DiagnosticoDetector(msPreparacion: resultado.msPreparacion, msModelo: resultado.msModelo,
                                          msTotal: resultado.msTotal, hz: Double(marcasDetector.count),
                                          mejorPuntuacion: resultado.filtro.mejorPuntuacion,
                                          descartadosPorTamano: resultado.filtro.descartadosPorTamano)
        metricas.registrarLatencia(etapa: "detector", milisegundos: resultado.msTotal)
        deteccion = resultado.filtro.deteccion
        aplicar(arbitro.alDetectarObjeto(deteccion, nombre: consulta.nombre))
        if deteccion != nil {
            estado = arbitro.enInspeccion() ? .inspeccion : .guiando
        } else if !arbitro.guiandoAhora(Date()) {
            estado = .buscando  // el guiado con el objeto fuera del encuadre (ancla 3D) llega con D08
        }
    }

    private func aplicar(_ decision: DecisionDeSalida) {
        haptica.aplicar(decision.haptica)
        if let voz = decision.voz { locutor.decir(voz) }
    }
}

/// Tiempos y puntuaciones del último fotograma procesado por el detector.
public struct DiagnosticoDetector: Equatable, Sendable {
    public var msPreparacion: Double = 0
    public var msModelo: Double = 0
    public var msTotal: Double = 0
    public var hz: Double = 0
    public var mejorPuntuacion: Float = 0
    public var descartadosPorTamano = 0
}
