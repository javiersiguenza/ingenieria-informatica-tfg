// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Convierte lo que ocurre durante una búsqueda en su registro de métricas (RF-10, D12). Lógica pura:
// recibe medidas y tiempos y devuelve una `SesionDeMetricas`; no toca disco, red ni reloj.
//
// Datos de cada tipo de evento (los leen las vistas panel.* del servidor, migración 0002):
//   latencia      Una por etapa al cerrar la búsqueda: etapa, n, media_ms, p50_ms, p95_ms, max_ms.
//   deteccion     hito = localizado (primer fotograma en que el detector confirma el objeto),
//                 perdido, recuperado (se vuelve a ver tras guiar con el ancla o perderlo) y
//                 alcance (centrado y a menos de 0,3 m: «lo tienes delante»); confianza, distancia_m.
//   aviso         Cada cambio a un nivel de obstáculo que se comunica: nivel, clase, distancia_m.
//   verificacion  Filtro de tamaño con LiDAR (RF-16): metodo = tamano; veredicto = rechazado, uno
//                 por racha de fotogramas con candidatos descartados (fotogramas, candidatos,
//                 episodio_ms), o aceptado cuando un candidato pasa el filtro y se confirma.
//                 Ruta lenta (RF-07, D14): metodo = vlm; veredicto = si, no o dudoso; con_deteccion
//                 (si había caja del detector o se preguntó por el centro de la imagen) y ms. La
//                 latencia de cada pregunta va además a la etapa «vlm» (sin la carga del modelo).

import Foundation
import Nucleo

/// Etapas cuya latencia se resume. `total` va del instante de captura del fotograma a que la
/// decisión del árbitro se entrega a la vibración, el sonido y la voz (RNF-03).
public enum EtapaDeLatencia: String, CaseIterable, Sendable {
    /// Una vez por búsqueda: traducción al inglés y cálculo del vector de texto.
    case traduccion, codificador
    /// Análisis de obstáculos con LiDAR (va a su propio ritmo, 10 veces por segundo).
    case obstaculos
    /// Por fotograma analizado: preparación de la imagen, modelo, decodificación y filtros,
    /// fusión 3D y árbitro de salida.
    case preparacion, detector, filtros, fusion, arbitro
    case total
    /// Bajo demanda: cada pregunta al modelo de visión y lenguaje (ruta lenta, D14).
    case vlm
}

/// Lo medido en un fotograma analizado por el detector.
public struct MedidasDeFotograma: Equatable, Sendable {
    public var msPreparacion: Double
    public var msModelo: Double
    public var msFiltros: Double
    public var msFusion: Double
    public var msArbitro: Double
    /// Del instante de captura del fotograma a la entrega de la señal; nil si no se pudo medir.
    public var msTotal: Double?
    /// Puntuación de la detección confirmada; nil si en este fotograma no se ve el objeto.
    public var confianza: Float?
    /// Distancia al objeto (LiDAR o, sin detección, ancla 3D), en metros.
    public var distancia: Float?
    /// Candidatos por encima del umbral descartados por tamaño físico imposible.
    public var descartadosPorTamano: Int
    /// Señal de hito que el árbitro dio al usuario en este fotograma.
    public var hito: SenalDeHito?

    public init(msPreparacion: Double = 0, msModelo: Double = 0, msFiltros: Double = 0, msFusion: Double = 0,
                msArbitro: Double = 0, msTotal: Double? = nil, confianza: Float? = nil, distancia: Float? = nil,
                descartadosPorTamano: Int = 0, hito: SenalDeHito? = nil) {
        self.msPreparacion = msPreparacion
        self.msModelo = msModelo
        self.msFiltros = msFiltros
        self.msFusion = msFusion
        self.msArbitro = msArbitro
        self.msTotal = msTotal
        self.confianza = confianza
        self.distancia = distancia
        self.descartadosPorTamano = descartadosPorTamano
        self.hito = hito
    }
}

public struct GrabadorDeSesion: Sendable {
    /// Tope de eventos por búsqueda de la plataforma.
    public static let maximoDeEventos = 500
    /// Hueco reservado para los resúmenes de latencia, que se añaden al cerrar.
    static let maximoDeSucesos = maximoDeEventos - EtapaDeLatencia.allCases.count
    /// Fotogramas sin descartes (s) que cierran una racha de rechazos del filtro de tamaño, y
    /// tiempo sin ver el objeto para que volver a verlo cuente como otro candidato aceptado.
    static let pausaEntreRachas: TimeInterval = 1
    static let unDiaMs = 24 * 60 * 60 * 1000

    public let id: UUID
    public let inicio: Date
    public let objetoEn: String?
    public let origen: OrigenDeVector
    public let escenarioID: Int?
    /// El objeto tiene rango de tamaño: el filtro con LiDAR puede descartar candidatos.
    public let filtroDeTamano: Bool

    private var latencias: [EtapaDeLatencia: ResumenDeLatencias] = [:]
    private var sucesos: [EventoDeMetricas] = []
    /// Sucesos que no cupieron en el tope de eventos.
    public private(set) var sucesosDescartados = 0
    public private(set) var fotogramas = 0
    private var localizado = false
    private var ultimaVezVisto: TimeInterval?
    private var racha: (inicio: TimeInterval, ultimo: TimeInterval, fotogramas: Int, candidatos: Int)?

    /// - Parameter consulta: de ella solo se conserva el origen del vector, si tiene rango de
    ///   tamaño y, únicamente cuando es del diccionario, el nombre en inglés.
    public init(id: UUID = UUID(), inicio: Date, consulta: ConsultaDeObjeto, escenarioID: Int? = nil) {
        self.id = id
        self.inicio = inicio
        origen = consulta.origen
        objetoEn = consulta.origen == .diccionario ? Codigo.objeto(consulta.textoIngles) : nil
        self.escenarioID = escenarioID
        filtroDeTamano = consulta.rangoTamano != nil
    }

    // MARK: - Durante la búsqueda

    public mutating func latencia(_ etapa: EtapaDeLatencia, milisegundos: Double) {
        latencias[etapa, default: ResumenDeLatencias()].anadir(milisegundos)
    }

    /// - Parameter t: segundos desde el inicio de la búsqueda.
    public mutating func fotograma(_ m: MedidasDeFotograma, t: TimeInterval) {
        fotogramas += 1
        latencia(.preparacion, milisegundos: m.msPreparacion)
        latencia(.detector, milisegundos: m.msModelo)
        latencia(.filtros, milisegundos: m.msFiltros)
        latencia(.fusion, milisegundos: m.msFusion)
        latencia(.arbitro, milisegundos: m.msArbitro)
        if let total = m.msTotal { latencia(.total, milisegundos: total) }

        anotarDescartes(m.descartadosPorTamano, t: t)

        var primerLocalizado = false
        if m.confianza != nil {
            // «Localizado» es del detector, no del árbitro: se anota aunque un peligro tape la señal.
            if !localizado {
                localizado = true
                primerLocalizado = true
                deteccion("localizado", m, t: t)
            }
            if filtroDeTamano, ultimaVezVisto.map({ t - $0 > Self.pausaEntreRachas }) ?? true {
                suceso(.verificacion, t: t, ["metodo": .codigo("tamano"), "veredicto": .codigo("aceptado")])
            }
            ultimaVezVisto = t
        }
        switch m.hito {
        case .localizado where !primerLocalizado: deteccion("recuperado", m, t: t)
        case .encontrado: deteccion("alcance", m, t: t)
        case .perdido: deteccion("perdido", m, t: t)
        default: break
        }
    }

    /// Cambio de nivel de obstáculo que se comunica al usuario. `libre` no es un aviso.
    public mutating func aviso(nivel: NivelAviso, clase: String?, distancia: Float?, t: TimeInterval) {
        let codigo: String
        switch nivel {
        case .libre: return
        case .precaucion: codigo = "precaucion"
        case .peligro: codigo = "peligro"
        case .desconocido: codigo = "desconocido"
        }
        var datos: [String: ValorDeDato] = [
            "nivel": .codigo(codigo),
            "clase": .codigo(clase.flatMap(Codigo.normalizar) ?? "ninguna"),
        ]
        if let distancia, distancia.isFinite { datos["distancia_m"] = .numero(Self.redondear(Double(distancia), 2)) }
        suceso(.aviso, t: t, datos)
    }

    /// Pregunta «¿es esto?» a la ruta lenta (D14). Nunca se guarda la pregunta ni la respuesta en
    /// texto: solo el veredicto.
    public mutating func verificacionVisual(_ veredicto: VeredictoVisual, conDeteccion: Bool, milisegundos: Double,
                                            t: TimeInterval) {
        latencia(.vlm, milisegundos: milisegundos)
        suceso(.verificacion, t: t, [
            "metodo": .codigo("vlm"), "veredicto": .codigo(veredicto.rawValue),
            "con_deteccion": .logico(conDeteccion), "ms": .entero(Int(milisegundos.rounded())),
        ])
    }

    // MARK: - Cierre

    /// Cierra la búsqueda y devuelve su registro. El grabador no se vuelve a usar.
    public mutating func cerrar(resultado: ResultadoBusqueda, t: TimeInterval) -> SesionDeMetricas {
        cerrarRacha()
        let duracion = Self.milisegundos(t)
        var eventos = sucesos.sorted { $0.tMs < $1.tMs }  // estable: respeta el orden de llegada
        for etapa in EtapaDeLatencia.allCases {
            guard let r = latencias[etapa], r.n > 0, let media = r.media, let p50 = r.percentil(50),
                  let p95 = r.percentil(95) else { continue }
            var datos: [String: ValorDeDato] = [
                "etapa": .codigo(etapa.rawValue), "n": .entero(r.n),
                "media_ms": .numero(Self.redondear(media, 2)), "p50_ms": .numero(Self.redondear(p50, 2)),
                "p95_ms": .numero(Self.redondear(p95, 2)), "max_ms": .numero(Self.redondear(r.maximo, 2)),
            ]
            // Si el tope de eventos recortó algo, queda dicho en el resumen de la búsqueda.
            if etapa == .total, sucesosDescartados > 0 { datos["sucesos_descartados"] = .entero(sucesosDescartados) }
            eventos.append(EventoDeMetricas(tipo: .latencia, tMs: duracion, datos: datos))
        }
        let fps = duracion >= 1000 && fotogramas > 0
            ? min(Self.redondear(Double(fotogramas) * 1000 / Double(duracion), 1), 240) : nil
        return SesionDeMetricas(id: id, inicio: inicio, escenarioID: escenarioID, objetoEn: objetoEn,
                                origenVector: origen, resultado: resultado, duracionMs: duracion, fpsMedio: fps,
                                eventos: eventos)
    }

    // MARK: - Interno

    private mutating func anotarDescartes(_ descartados: Int, t: TimeInterval) {
        if descartados > 0 {
            if racha == nil { racha = (t, t, 0, 0) }
            racha?.ultimo = t
            racha?.fotogramas += 1
            racha?.candidatos += descartados
        } else if let r = racha, t - r.ultimo > Self.pausaEntreRachas {
            cerrarRacha()
        }
    }

    private mutating func cerrarRacha() {
        guard let r = racha else { return }
        racha = nil
        suceso(.verificacion, t: r.inicio, [
            "metodo": .codigo("tamano"), "veredicto": .codigo("rechazado"),
            "fotogramas": .entero(r.fotogramas), "candidatos": .entero(r.candidatos),
            "episodio_ms": .entero(Self.milisegundos(r.ultimo - r.inicio)),
        ])
    }

    private mutating func deteccion(_ hito: String, _ m: MedidasDeFotograma, t: TimeInterval) {
        var datos: [String: ValorDeDato] = ["hito": .codigo(hito)]
        if let c = m.confianza, c.isFinite { datos["confianza"] = .numero(Self.redondear(Double(c), 3)) }
        if let d = m.distancia, d.isFinite { datos["distancia_m"] = .numero(Self.redondear(Double(d), 2)) }
        suceso(.deteccion, t: t, datos)
    }

    private mutating func suceso(_ tipo: TipoDeEvento, t: TimeInterval, _ datos: [String: ValorDeDato]) {
        guard sucesos.count < Self.maximoDeSucesos else {
            sucesosDescartados += 1
            return
        }
        sucesos.append(EventoDeMetricas(tipo: tipo, tMs: Self.milisegundos(t), datos: datos))
    }

    static func milisegundos(_ segundos: TimeInterval) -> Int {
        guard segundos.isFinite else { return 0 }
        return min(max(Int((segundos * 1000).rounded()), 0), unDiaMs)
    }

    static func redondear(_ valor: Double, _ decimales: Int) -> Double {
        let factor = pow(10, Double(decimales))
        return (valor * factor).rounded() / factor
    }
}
