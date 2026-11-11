// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Une los módulos: sesión AR → monitor de obstáculos y detector → árbitro → háptica y voz. La máquina
// de estados completa de la búsqueda (figura A6) se implementa con D07 (voz) y D08–D10 (guiado);
// por ahora: reposo → buscando ⇄ guiando, con el objeto elegido en un selector (modo de pruebas).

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

    @ObservationIgnored let sesion = SesionAR()
    @ObservationIgnored private let monitor = MonitorDeObstaculos()
    @ObservationIgnored private let detector: DetectorDeObjetos
    @ObservationIgnored private let diccionario: DiccionarioDeConsultas?
    @ObservationIgnored private var marcasDetector: [CFTimeInterval] = []
    @ObservationIgnored private let metricas: RegistroDeMetricas
    @ObservationIgnored private var arbitro = ArbitroDeSalida()
    @ObservationIgnored private let haptica = GuiaHaptica()
    @ObservationIgnored private let locutor = Locutor()

    @ObservationIgnored private let intervaloAnalisis: TimeInterval = 0.1
    @ObservationIgnored private var ultimoAnalisis: TimeInterval = 0
    @ObservationIgnored private var detectorOcupado = false

    public init(detector: DetectorDeObjetos, diccionario: DiccionarioDeConsultas?,
                metricas: RegistroDeMetricas = RegistroDeMetricasNulo()) {
        self.detector = detector
        self.diccionario = diccionario
        self.metricas = metricas
        objetos = diccionario?.entradas.compactMap(\.es.first) ?? []
        grupos = diccionario?.grupos ?? []
        sesion.alCambiarAnclas { [weak self] anclas in self?.monitor.actualizarSuelo(con: anclas) }
        sesion.alRecibirFotograma { [weak self] frame in self?.procesar(frame) }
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
