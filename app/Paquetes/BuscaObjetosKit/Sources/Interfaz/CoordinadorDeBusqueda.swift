// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Une los módulos: sesión AR → monitor de obstáculos y detector → árbitro → háptica y voz. La máquina
// de estados completa de la búsqueda (figura A6) se implementa con D07 (voz) y D08–D10 (guiado);
// en D01 la app arranca en reposo con el aviso de obstáculos de la prueba de concepto funcionando.

import ARKit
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
    public var vozActiva = true {
        didSet { arbitro.vozActiva = vozActiva }
    }
    public var errorSoporte: String? { sesion.errorSoporte }

    @ObservationIgnored let sesion = SesionAR()
    @ObservationIgnored private let monitor = MonitorDeObstaculos()
    @ObservationIgnored private let detector: DetectorDeObjetos
    @ObservationIgnored private let metricas: RegistroDeMetricas
    @ObservationIgnored private var arbitro = ArbitroDeSalida()
    @ObservationIgnored private let haptica = GuiaHaptica()
    @ObservationIgnored private let locutor = Locutor()

    @ObservationIgnored private let intervaloAnalisis: TimeInterval = 0.1
    @ObservationIgnored private var ultimoAnalisis: TimeInterval = 0
    @ObservationIgnored private var detectorOcupado = false

    public init(detector: DetectorDeObjetos = DetectorNoDisponible(),
                metricas: RegistroDeMetricas = RegistroDeMetricasNulo()) {
        self.detector = detector
        self.metricas = metricas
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
        Task { [weak self, detector] in
            let resultado = await detector.detectar(en: frame)
            guard let self else { return }
            self.detectorOcupado = false
            self.deteccion = resultado
            if let resultado, let mensaje = self.arbitro.alDetectarObjeto(
                resultado, nombre: consulta.nombre, obstaculo: self.obstaculo) {
                self.locutor.decir(mensaje)
            }
        }
    }

    private func aplicar(_ decision: DecisionDeSalida) {
        if let salida = decision.haptica { haptica.aplicar(salida) }
        if let voz = decision.voz { locutor.decir(voz) }
    }
}
