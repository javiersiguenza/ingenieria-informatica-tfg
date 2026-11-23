// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Une los módulos: sesión AR → monitor de obstáculos y detector → árbitro → háptica, sonido y voz
// (D09). Estados (figura A6): reposo → buscando ⇄ guiando ⇄ inspección (D10) ⇄ fuera de encuadre
// (ancla 3D, D08) → encontrado («¿Lo tienes?», D15) → reposo. La búsqueda termina solo cuando el
// usuario confirma que tiene el objeto, cuando la cancela o cuando se agota el tiempo máximo (D15).

import ARKit
import Consulta
import Datos
import Guiado
import Nucleo
import Observation
import Percepcion
import Seguridad
import UIKit

@MainActor
@Observable
public final class CoordinadorDeBusqueda {
    public private(set) var estado: EstadoBusqueda = .reposo
    public private(set) var obstaculo = EstadoObstaculo()
    public private(set) var deteccion: Deteccion?
    public private(set) var consulta: ConsultaDeObjeto?
    /// Dónde queda el ancla 3D del objeto respecto al móvil (nil si no hay ancla). Se actualiza con
    /// cada resultado del detector, se vea o no el objeto.
    public private(set) var ancla: PosicionRelativa?
    /// Dónde está apoyado el objeto (modo inspección, D10); nil si no hay ancla 3D. Diagnóstico.
    public private(set) var apoyo: ApoyoDelObjeto?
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
    /// Tono espacial de guiado (RF-17): suena con cada pulso de vibración, por el lado del objeto.
    public var sonidoActivo = true {
        didSet {
            arbitro.sonidoActivo = sonidoActivo
            if !sonidoActivo { sonora.salida = nil }
        }
    }
    /// Velocidad de la voz propia de la app (ajustes, D18); con VoiceOver manda la de VoiceOver.
    public var velocidadVoz: Double = 0.5 {
        didSet { locutor.velocidad = velocidadVoz }
    }
    /// Intensidad de la vibración elegida por el usuario (ajustes, D18).
    public var intensidadHaptica: Double = 1 {
        didSet { haptica.intensidadUsuario = intensidadHaptica }
    }
    public var errorSoporte: String? { sesion.errorSoporte }
    /// La app ha preguntado «¿Lo tienes?» y espera respuesta (D15): el Magic Tap confirma.
    public var preguntaPendiente: Bool { estado == .encontrado }
    /// Preguntas automáticas de la búsqueda en curso, por indicio (diagnóstico, D15).
    public private(set) var preguntasDeFin: [IndicioDeFin: Int] = [:]
    /// Cómo terminó la última búsqueda (diagnóstico, D15).
    public private(set) var ultimoFin: String?
    /// Estado del codificador de texto de respaldo (carga, autocomprobación y último tiempo).
    public private(set) var estadoCodificador = "Codificador de texto: no incluido en la app"
    public private(set) var codificadorListo = false

    @ObservationIgnored let sesion = SesionAR()
    @ObservationIgnored private let monitor = MonitorDeObstaculos()
    @ObservationIgnored private let detector: DetectorDeObjetos
    @ObservationIgnored private let anclaDeObjeto = AnclaDeObjeto()
    @ObservationIgnored private let planos = PlanosHorizontales()
    /// Pose de la cámara del último fotograma y si el seguimiento de ARKit es fiable.
    @ObservationIgnored private var camaraActual: PoseDeCamara?
    @ObservationIgnored private var seguimientoFiable = false
    @ObservationIgnored private let diccionario: DiccionarioDeConsultas?
    @ObservationIgnored private var codificador: CodificadorConDiccionario
    @ObservationIgnored private var marcasDetector: [CFTimeInterval] = []
    /// Registro de métricas de la búsqueda en curso (RF-10, D12).
    @ObservationIgnored let metricas: RegistroDeMetricas
    @ObservationIgnored private var arbitro = ArbitroDeSalida()
    @ObservationIgnored private let haptica = GuiaHaptica()
    @ObservationIgnored private let sonora = GuiaSonora()
    @ObservationIgnored private let locutor = Locutor()

    /// Sitios que el usuario ha rechazado en esta búsqueda («no es esto», 2026-11-19).
    @ObservationIgnored private var sitiosDescartados = SitiosDescartados()
    /// Comprobación automática con el modelo de visión al localizar (2026-11-19; se puede desactivar
    /// en Ajustes para comparar en V05). Sin modelo en la app no hace nada.
    public var verificacionAutomatica = true
    /// La pantalla conecta aquí la ruta lenta: se le pide comprobar el sitio recién localizado.
    @ObservationIgnored public var alNecesitarComprobacion: ((SIMD3<Float>) -> Void)?
    @ObservationIgnored private var comprobacion = VerificacionAutomatica()
    /// Hay una comprobación pedida y sin respuesta: no se pide otra (un fotograma que ya estaba en
    /// el detector podía pedirla dos veces).
    @ObservationIgnored private var comprobacionEnCurso = false
    /// Sitios dudosos de los que ya se ha avisado al llegar.
    @ObservationIgnored private var dudososAvisados = SitiosDescartados()
    /// Comprobaciones automáticas de la búsqueda en curso, por veredicto (diagnóstico).
    public private(set) var comprobaciones: [String: Int] = [:]

    /// Rechazos de la búsqueda en curso (diagnóstico y sugerencia de describir el objeto).
    public private(set) var rechazos = 0
    /// Última búsqueda terminada como encontrada, por si el usuario dice enseguida «no es esto»
    /// (p. ej. confirmó sin querer): consulta, sitios ya descartados y dónde estaba lo que confirmó.
    @ObservationIgnored private var recienTerminada: (consulta: ConsultaDeObjeto, sitios: SitiosDescartados,
                                                      rechazos: Int, fin: Date)?
    /// Se puede retomar la última búsqueda con «no es esto».
    public var puedeRetomar: Bool {
        guard estado == .reposo, let r = recienTerminada else { return false }
        return Date().timeIntervalSince(r.fin) < FinDeBusqueda.plazoParaRetomar
    }

    /// Lo que se guardaría con «guárdalo como…» (D13): lo que se busca o lo que se acaba de encontrar.
    var consultaParaGuardar: ConsultaDeObjeto? { consulta ?? (puedeRetomar ? recienTerminada?.consulta : nil) }

    /// Fin de la búsqueda (D15): cuándo preguntar «¿Lo tienes?» y el tiempo máximo.
    @ObservationIgnored private var vigilante = VigilanteDeFin()
    @ObservationIgnored private var temporizador: Task<Void, Never>?
    @ObservationIgnored private var numeroDeBusqueda = 0
    /// Tiempo activo de la búsqueda: en segundo plano no cuenta (2026-11-23).
    @ObservationIgnored private var cronometro = RelojDeBusqueda(inicio: 0)
    @ObservationIgnored private var enSegundoPlano = false
    /// Mapa de profundidad del último fotograma (para ver si algo tapa el ancla, D15).
    @ObservationIgnored private var profundidadActual: CVPixelBuffer?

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
        sesion.alCambiarAnclas { [weak self] anclas in
            self?.monitor.actualizarSuelo(con: anclas)
            self?.anclaDeObjeto.actualizar(con: anclas)
            self?.planos.actualizar(con: anclas)
        }
        sesion.alRetirarAnclas { [weak self] anclas in self?.planos.retirar(anclas) }
        sesion.alRecibirFotograma { [weak self] frame in self?.procesar(frame) }
        // Vibración y sonido comparten ritmo: el tono suena con cada pulso de guiado.
        haptica.alPulsar = { [weak self] in
            guard let self else { return }
            self.sonora.pulso(atenuado: self.locutor.hablando)
        }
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
        sonora.detener()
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
                self?.estadoCodificador = String(format: "Codificador de texto: «%@» en %.1f ms (%@)", ingles, ms,
                                                 self?.diccionario?.entrada(ingles: ingles) != nil ? "diccionario" : "modelo")
                self?.iniciar(consulta, preparacion: [.codificador: ms])
            } catch {
                self?.estadoCodificador = "Codificador de texto: no se pudo calcular «\(ingles)» (\(error))"
            }
        }
    }

    /// Búsqueda con una consulta ya construida (voz, D07).
    /// - Parameter preparacion: lo que tardaron la traducción y el codificador, para las métricas.
    func iniciar(_ consulta: ConsultaDeObjeto, preparacion: [EtapaDeLatencia: Double] = [:]) {
        let nombre = consulta.nombre
        // Si se pide otra vez con la búsqueda en marcha (p. ej. describiendo mejor el objeto tras un
        // rechazo), los sitios ya descartados se conservan; una búsqueda nueva empieza sin ninguno.
        if estado == .reposo {
            sitiosDescartados.vaciar()
            rechazos = 0
            comprobacion.reiniciar()
            comprobacionEnCurso = false
            dudososAvisados.vaciar()
            comprobaciones = [:]
        }
        recienTerminada = nil
        self.consulta = consulta
        detector.fijar(consulta)
        actualizarExclusiones()
        arbitro.reiniciarGuiado(ahora: Date())
        sonora.salida = nil
        olvidarAncla()
        deteccion = nil
        ultimaVezVisto = nil
        estado = .buscando
        vigilante.reiniciar()
        preguntasDeFin = [:]
        cronometro = RelojDeBusqueda(inicio: RegistroDeMetricasLocal.segundosContinuos())
        programarTiempoMaximo()
        // Si había otra búsqueda abierta, el registro la cierra como cancelada.
        metricas.iniciarBusqueda(consulta, preparacion: preparacion)
        if enSegundoPlano { pausarBusqueda() }  // la voz terminó de preparar la consulta ya fuera
        locutor.decir(MensajeHablado("Buscando \(nombre)", prioridad: .novedad))
    }

    /// Para el locutor mientras el micrófono está abierto (D07).
    func pausarVoz(_ pausa: Bool) {
        locutor.enPausa = pausa
        sonora.enPausa = pausa
    }

    /// Respuesta hablada fuera del árbitro (confirmaciones y errores de la voz, D07).
    func decir(_ texto: String, encolar: Bool = false) {
        if encolar { locutor.encolar(texto) } else { locutor.decir(MensajeHablado(texto, prioridad: .novedad)) }
    }

    /// Hay un obstáculo en peligro que no es el apoyo del objeto (lo mismo que decide el árbitro).
    public private(set) var peligroReal = false

    /// Última vez que el detector vio el objeto (con detección confirmada).
    public private(set) var ultimaVezVisto: Date?

    /// Segundos desde que se vio por última vez, si ahora se guía con lo que se recuerda (ancla 3D
    /// sin detección durante más de un parpadeo); nil si se está viendo o no hay ancla.
    public var vistoHace: Double? {
        guard deteccion == nil, ancla != nil, let ultimaVezVisto else { return nil }
        let s = Date().timeIntervalSince(ultimaVezVisto)
        return s > ArbitroDeSalida.margenRecuerdo ? s : nil
    }

    /// Resumen hablado del momento (un toque en la zona táctil, D18).
    public var fraseDeEstado: String {
        let distancia = deteccion?.distancia ?? ancla?.distancia
        let direccion = deteccion?.direccion ?? ancla?.direccion
        if let error = errorSoporte { return error }
        return InteraccionSinVista.fraseDeEstado(estado: estado, nombre: consulta?.nombre, distancia: distancia,
                                                 direccion: direccion, obstaculo: obstaculo, vistoHace: vistoHace)
    }

    public func decirEstado() {
        locutor.decir(MensajeHablado(fraseDeEstado, prioridad: .novedad))
    }

    /// Diccionario y codificador para construir consultas desde la voz (D07).
    var diccionarioCargado: DiccionarioDeConsultas? { diccionario }
    var codificadorActual: CodificadorConDiccionario { codificador }

    public func cancelar() {
        if estado != .reposo { ultimoFin = "cancelada" }
        terminar(.cancelado)
    }

    // MARK: - Fin de la búsqueda (D15)

    /// «Lo tengo» (mantener pulsado, rotor o voz): única forma de terminar con éxito.
    public func confirmarEncontrado() {
        guard estado != .reposo, let consulta else { return }
        let nombre = consulta.nombre
        var sitios = sitiosDescartados
        if let punto = anclaDeObjeto.posicion { sitios.anadir(punto) }
        let rechazosPrevios = rechazos
        ultimoFin = "encontrado (confirmado)"
        terminar(.encontrado)
        recienTerminada = (consulta, sitios, rechazosPrevios, Date())
        emitirHito(.terminado)
        locutor.decir(MensajeHablado(FinDeBusqueda.fraseConfirmado(nombre: nombre), prioridad: .novedad))
    }

    /// «No es esto»: lo que el usuario tiene delante (lo ha tocado) no es el objeto. Se descarta el
    /// sitio del ancla 3D, se olvida el ancla y se busca de nuevo, exigiendo otra vez lo de localizar.
    /// Vale tanto si la app preguntaba «¿Lo tienes?» como en pleno guiado.
    public func rechazarObjetoActual() {
        if estado == .reposo {
            retomarTrasRechazo()
            return
        }
        guard let consulta else { return }
        if let punto = anclaDeObjeto.posicion { sitiosDescartados.anadir(punto) }
        actualizarExclusiones()
        rechazos += 1
        if estado == .encontrado { vigilante.negar(ahora: CACurrentMediaTime()) }
        olvidarAncla()
        deteccion = nil
        arbitro.guiadoEnPausa = false
        arbitro.reiniciarGuiado(ahora: Date())
        estado = .buscando
        haptica.aplicar(arbitro.haptica(Date()))
        sonora.salida = nil
        locutor.decir(MensajeHablado(FinDeBusqueda.fraseRechazo(nombre: consulta.nombre, primero: rechazos == 1,
                                                                conAtributos: consulta.conAtributos),
                                     prioridad: .novedad))
    }

    /// «No es esto» poco después de terminar como encontrada: se retoma la búsqueda con ese sitio
    /// descartado. Para las métricas, la búsqueda anterior queda como encontrada y esta es otra.
    private func retomarTrasRechazo() {
        guard puedeRetomar, let r = recienTerminada else {
            locutor.decir(MensajeHablado(InteraccionSinVista.sinBusqueda, prioridad: .novedad))
            return
        }
        recienTerminada = nil
        iniciar(r.consulta)
        sitiosDescartados = r.sitios
        rechazos = r.rechazos + 1
        actualizarExclusiones()
        locutor.decir(MensajeHablado(FinDeBusqueda.fraseRetomar(nombre: r.consulta.nombre), prioridad: .novedad))
    }

    /// Sitios rechazados por el usuario más los apartados por la comprobación automática: el detector
    /// ignora lo que cae en ellos.
    private func actualizarExclusiones() {
        var todos = sitiosDescartados
        for p in comprobacion.apartadosVigentes(ahora: CACurrentMediaTime()) { todos.anadir(p) }
        detector.descartar(todos)
    }

    // MARK: - Comprobación automática al localizar

    /// Resultado de la comprobación automática del sitio recién localizado (nil = no se pudo
    /// comprobar: se guía igual, sin bloquear la búsqueda por un fallo del modelo).
    func resultadoComprobacion(_ veredicto: VeredictoVisual?, punto: SIMD3<Float>) {
        comprobacionEnCurso = false
        comprobaciones[veredicto?.rawValue ?? "error", default: 0] += 1
        guard let consulta, estado != .reposo else { return }
        switch veredicto {
        case .no:
            comprobacion.apartar(punto, ahora: CACurrentMediaTime())
            actualizarExclusiones()
            olvidarAncla()
            deteccion = nil
            arbitro.reiniciarGuiado(ahora: Date())
            haptica.aplicar(arbitro.haptica(Date()))
            sonora.salida = nil
            locutor.decir(MensajeHablado(VerificacionAutomatica.fraseApartado(nombre: consulta.nombre), prioridad: .novedad))
        case .dudoso:
            comprobacion.aceptar(punto)
            locutor.decir(MensajeHablado(VerificacionAutomatica.fraseDudoso(nombre: consulta.nombre), prioridad: .novedad))
        case .si:
            comprobacion.aceptar(punto)
            locutor.decir(MensajeHablado(VerificacionAutomatica.fraseConfirmado(nombre: consulta.nombre,
                                                                                 direccion: ancla?.direccion ?? deteccion?.direccion),
                                         prioridad: .novedad))
        case nil:
            comprobacion.aceptar(punto)
        }
    }

    /// Los sitios apartados que vencen vuelven a contar; si no se está guiando a otro, se avisa.
    private func vencerApartados(ahora: TimeInterval) {
        let vencidos = comprobacion.vencer(ahora: ahora)
        guard !vencidos.isEmpty, let consulta else { return }
        actualizarExclusiones()
        if !arbitro.guiandoAhora(Date()) {
            locutor.decir(MensajeHablado(VerificacionAutomatica.fraseVuelta(nombre: consulta.nombre), prioridad: .novedad))
        }
    }

    /// «No» a «¿Lo tienes?» (aún no lo tiene en la mano): se vuelve a guiar sin esperar.
    public func negarEncontrado() {
        guard estado == .encontrado else { return }
        vigilante.negar(ahora: CACurrentMediaTime())
        reanudarGuiado()
        locutor.decir(MensajeHablado("Sigo guiando", prioridad: .novedad))
    }

    // MARK: - Segundo plano

    public func pasarASegundoPlano() {
        enSegundoPlano = true
        pausarBusqueda()
    }

    private func pausarBusqueda() {
        guard estado != .reposo, !cronometro.enPausa else { return }
        temporizador?.cancel()
        cronometro.pausar(RegistroDeMetricasLocal.segundosContinuos())
        sonora.salida = nil
        // Tiempo para acabar de guardar antes de que iOS suspenda la app.
        var tarea = UIBackgroundTaskIdentifier.invalid
        let terminarTarea = { @MainActor in
            guard tarea != .invalid else { return }
            UIApplication.shared.endBackgroundTask(tarea)
            tarea = .invalid
        }
        tarea = UIApplication.shared.beginBackgroundTask { MainActor.assumeIsolated { terminarTarea() } }
        metricas.pausarBusqueda()
        let metricas = self.metricas
        Task { @MainActor in
            await metricas.esperarGuardado()
            terminarTarea()
        }
    }

    public func volverAPrimerPlano() {
        enSegundoPlano = false
        guard estado != .reposo, let nombre = consulta?.nombre,
              let pausa = cronometro.reanudar(RegistroDeMetricasLocal.segundosContinuos()) else { return }
        guard pausa <= RelojDeBusqueda.esperaEnSegundoPlano else {
            ultimoFin = "cancelada (segundo plano)"
            terminar(.cancelado)
            locutor.decir(MensajeHablado(RelojDeBusqueda.fraseCancelada(nombre: nombre), prioridad: .novedad))
            return
        }
        metricas.reanudarBusqueda()
        programarTiempoMaximo()
        locutor.decir(MensajeHablado(RelojDeBusqueda.fraseReanudada(nombre: nombre), prioridad: .novedad))
    }

    private func programarTiempoMaximo() {
        temporizador?.cancel()
        numeroDeBusqueda += 1
        let numero = numeroDeBusqueda
        let restante = cronometro.restante(de: FinDeBusqueda.tiempoMaximo, RegistroDeMetricasLocal.segundosContinuos())
        temporizador = Task { [weak self] in
            try? await Task.sleep(for: .seconds(restante))
            guard !Task.isCancelled else { return }
            self?.agotarTiempo(numero)
        }
    }

    private func agotarTiempo(_ numero: Int) {
        guard numero == numeroDeBusqueda, estado != .reposo, let nombre = consulta?.nombre else { return }
        ultimoFin = "tiempo agotado"
        terminar(.tiempo)
        emitirHito(.perdido)
        locutor.decir(MensajeHablado(FinDeBusqueda.fraseTiempoAgotado(nombre: nombre), prioridad: .novedad))
    }

    private func preguntarSiLoTiene(_ indicio: IndicioDeFin) {
        let primera = preguntasDeFin.values.reduce(0, +) == 0
        preguntasDeFin = vigilante.preguntas
        estado = .encontrado
        arbitro.guiadoEnPausa = true
        haptica.aplicar(arbitro.haptica(Date()))
        sonora.salida = nil
        emitirHito(.pregunta)
        locutor.decir(MensajeHablado(FinDeBusqueda.frasePregunta(primera: primera), prioridad: .novedad))
        print("[fin] ¿Lo tienes? (indicio: \(indicio.rawValue))")
    }

    private func reanudarGuiado() {
        arbitro.guiadoEnPausa = false
        // El siguiente resultado del detector fija el estado real (guiando, inspección…).
        estado = arbitro.guiandoAhora(Date()) ? (arbitro.enInspeccion() ? .inspeccion : .guiando) : .buscando
        haptica.aplicar(arbitro.haptica(Date()))
    }

    private func emitirHito(_ hito: SenalDeHito) {
        haptica.senalar(hito)
        if sonidoActivo { sonora.senalar(hito) }
    }

    /// Lo que el vigilante necesita saber del fotograma: si se ve el objeto, dónde se ha medido y si
    /// el LiDAR ve algo delante de su ancla.
    private func observacionDeFin(_ deteccion: Deteccion?, camara: PoseDeCamara?) -> ObservacionDeFin {
        var o = ObservacionDeFin(visto: deteccion != nil, distancia: deteccion?.distancia ?? ancla?.distancia,
                                 enInspeccion: arbitro.enInspeccion(), anclaEnEncuadre: ancla?.enEncuadre ?? false)
        if let d = deteccion, let profundidad = d.distancia, let camara {
            o.punto = Fusion3D.puntoEnMundo(x: d.x + d.ancho / 2, y: d.y + d.alto / 2, profundidad: profundidad, camara: camara)
        }
        if deteccion == nil, seguimientoFiable, let punto = anclaDeObjeto.posicion, let actual = camaraActual,
           let mapa = profundidadActual, let p = Fusion3D.proyectar(punto, camara: actual),
           (0...1).contains(p.x), (0...1).contains(p.y) {
            o.profundidadDelAncla = p.profundidad
            o.profundidadMedida = Profundidad.mediana(en: Orientacion.retratoASensor(x: p.x, y: p.y), mapa: mapa)
        }
        return o
    }

    // MARK: - Ruta lenta (D14)

    /// Estado antes de pasar a `verificando`, para volver a él.
    @ObservationIgnored private var estadoAntesDeVerificar: EstadoBusqueda?

    /// Sesión de ARKit, para tomar el último fotograma.
    var sesionAR: ARSession? { sesion.session }

    /// Pausa el detector y el guiado mientras responde el modelo de visión y lenguaje (AD-10): el
    /// detector no recibe fotogramas en `verificando` y la vibración de guiado se calla. El aviso de
    /// obstáculos sigue funcionando.
    func entrarEnVerificacion() {
        guard estado != .verificando else { return }
        estadoAntesDeVerificar = estado
        estado = .verificando
        haptica.aplicar(.silencio)
        sonora.salida = nil
    }

    /// Vuelve a donde estaba; el siguiente fotograma del detector corrige el estado. Si la búsqueda
    /// se canceló mientras tanto, se queda en reposo.
    func salirDeVerificacion() {
        guard estado == .verificando else { return }
        estado = estadoAntesDeVerificar ?? .reposo
        estadoAntesDeVerificar = nil
        if estado == .reposo { haptica.aplicar(arbitro.haptica(Date())) }
    }

    /// Respuesta de la ruta lenta para las métricas de la búsqueda en curso.
    func registrarVerificacionVisual(_ veredicto: VeredictoVisual, conDeteccion: Bool, milisegundos: Double) {
        metricas.registrarVerificacionVisual(veredicto, conDeteccion: conDeteccion, milisegundos: milisegundos)
    }

    /// Fin de la búsqueda con su resultado para las métricas: «encontrado» solo si lo confirma el
    /// usuario, «tiempo» al agotarse el tiempo máximo y «cancelado» en los demás casos.
    func terminar(_ resultado: ResultadoBusqueda) {
        guard estado != .reposo else { return }
        temporizador?.cancel()
        temporizador = nil
        vigilante.reiniciar()
        estadoAntesDeVerificar = nil
        metricas.finalizarBusqueda(resultado)
        estado = .reposo
        consulta = nil
        deteccion = nil
        diagnostico = DiagnosticoDetector()
        olvidarAncla()
        arbitro.reiniciarGuiado()
        haptica.aplicar(arbitro.haptica(Date()))
        sonora.salida = nil
    }

    // MARK: - Bucle por fotograma

    private func olvidarAncla() {
        anclaDeObjeto.reiniciar(session: sesion.session)
        ancla = nil
        apoyo = nil
    }

    private func procesar(_ frame: ARFrame) {
        camaraActual = PoseDeCamara(frame)
        profundidadActual = (frame.smoothedSceneDepth ?? frame.sceneDepth)?.depthMap
        if case .normal = frame.camera.trackingState { seguimientoFiable = true } else { seguimientoFiable = false }
        analizarObstaculos(frame)
        buscarObjeto(frame)
    }

    private func analizarObstaculos(_ frame: ARFrame) {
        guard frame.timestamp - ultimoAnalisis >= intervaloAnalisis, let session = sesion.session else { return }
        ultimoAnalisis = frame.timestamp
        let inicio = CACurrentMediaTime()
        let nuevo = monitor.analizar(frame, session: session)
        msAnalisisObstaculos = (CACurrentMediaTime() - inicio) * 1000
        metricas.registrarLatencia(.obstaculos, milisegundos: msAnalisisObstaculos)
        guard nuevo != obstaculo else { return }
        let anterior = obstaculo
        obstaculo = nuevo
        aplicar(arbitro.alCambiarObstaculo(de: anterior, a: nuevo))
        peligroReal = arbitro.peligroReal(Date())
        // Métricas: solo los avisos que se comunican (en modo inspección la superficie donde se
        // apoya el objeto no se avisa).
        if nuevo.nivel != anterior.nivel, !arbitro.esApoyoDelObjeto(nuevo, ahora: Date()) {
            metricas.registrarAviso(nuevo)
        }
    }

    /// Solo se pasa el fotograma al detector mientras se busca y si está libre (descarta, no encola: AD-06).
    private func buscarObjeto(_ frame: ARFrame) {
        guard [.buscando, .candidato, .guiando, .fueraDeEncuadre, .inspeccion, .encontrado].contains(estado),
              let consulta, !detectorOcupado else { return }
        detectorOcupado = true
        let resolucion = frame.camera.imageResolution
        tamanoImagen = CGSize(width: resolucion.height, height: resolucion.width)
        // La detección corresponde a este fotograma: su pose es la que sitúa el objeto en el mundo.
        let camara = seguimientoFiable ? camaraActual : nil
        // Instante de captura, en el mismo reloj que CACurrentMediaTime: origen de la latencia total.
        let captura = frame.timestamp
        Task { [weak self, detector] in
            let resultado = await detector.detectar(en: frame)
            self?.alDetectar(resultado, consulta: consulta, camara: camara, captura: captura)
        }
    }

    /// - Parameter camara: pose del fotograma analizado; nil si ARKit no tenía un seguimiento fiable.
    private func alDetectar(_ resultado: ResultadoDeteccion, consulta: ConsultaDeObjeto, camara: PoseDeCamara?,
                            captura: TimeInterval) {
        detectorOcupado = false
        // La consulta pudo cambiar o cancelarse mientras el detector trabajaba; durante la ruta lenta
        // se descarta el fotograma que ya estaba en marcha.
        guard consulta == self.consulta, estado != .reposo, estado != .verificando else { return }
        let ahora = CACurrentMediaTime()
        vencerApartados(ahora: ahora)
        marcasDetector.append(ahora)
        marcasDetector.removeAll { ahora - $0 > 1 }
        diagnostico = DiagnosticoDetector(msPreparacion: resultado.msPreparacion, msModelo: resultado.msModelo,
                                          msTotal: resultado.msTotal, hz: Double(marcasDetector.count),
                                          mejorPuntuacion: resultado.filtro.mejorPuntuacion,
                                          descartadosPorTamano: resultado.filtro.descartadosPorTamano)
        deteccion = resultado.filtro.deteccion
        if deteccion != nil { ultimaVezVisto = Date() }
        ancla = fusionar(deteccion, camara: camara, ahora: ahora)
        // Modo inspección (D10): con el punto 3D del objeto se busca el plano donde está apoyado.
        apoyo = ancla == nil ? nil : anclaDeObjeto.posicion.map {
            ApoyoDelObjeto.estimar(objeto: $0, planos: planos.todos)
        }
        arbitro.fijarApoyo(apoyo)
        // Fin de la búsqueda (D15): ¿parece que la mano ha llegado al objeto?
        switch vigilante.observar(observacionDeFin(deteccion, camara: camara), ahora: ahora) {
        case .preguntar(let indicio): preguntarSiLoTiene(indicio)
        case .reanudar: reanudarGuiado()
        case .nada: break
        }
        let trasFusion = CACurrentMediaTime()
        var decision = arbitro.alDetectarObjeto(deteccion, ancla: deteccion == nil ? ancla : nil, nombre: consulta.nombre)
        let hitoOriginal = decision.hito
        var pedirComprobacion: SIMD3<Float>?
        // Visto en un sitio aún sin comprobar: antes de anunciarlo, lo comprueba el modelo de visión.
        // No depende de la señal «localizado» del árbitro, que se calla con un obstáculo en peligro
        // (en la prueba del 2026-11-19 la mesa a 30 cm la tapó y nunca se comprobó nada).
        if deteccion != nil, let punto = anclaDeObjeto.posicion {
            if verificacionAutomatica, !comprobacionEnCurso, alNecesitarComprobacion != nil, comprobacion.debeComprobar(punto) {
                comprobacionEnCurso = true
                decision.voz = MensajeHablado(VerificacionAutomatica.fraseComprobando(), prioridad: .novedad)
                decision.hito = nil
                pedirComprobacion = punto
                print("[comprobación] sitio nuevo a \(String(format: "%.2f", deteccion?.distancia ?? -1)) m: se pregunta al modelo")
            } else if decision.hito == .localizado, comprobacion.esDudoso(punto), !dudososAvisados.contiene(punto) {
                dudososAvisados.anadir(punto)
                decision.voz = MensajeHablado(VerificacionAutomatica.fraseLlegadaADudoso(nombre: consulta.nombre),
                                              prioridad: .novedad)
            }
        }
        aplicar(decision)
        peligroReal = arbitro.peligroReal(Date())
        if let punto = pedirComprobacion { alNecesitarComprobacion?(punto) }
        let trasSenal = CACurrentMediaTime()
        // Del instante de captura a la señal entregada (RNF-03). Un valor absurdo (relojes distintos,
        // app detenida en el depurador) no se registra.
        let total = (trasSenal - captura) * 1000
        metricas.registrarFotograma(MedidasDeFotograma(
            msPreparacion: resultado.msPreparacion, msModelo: resultado.msModelo,
            msFiltros: max(resultado.msTotal - resultado.msPreparacion - resultado.msModelo, 0),
            msFusion: (trasFusion - ahora) * 1000, msArbitro: (trasSenal - trasFusion) * 1000,
            msTotal: (0...5000).contains(total) ? total : nil,
            confianza: deteccion?.puntuacion, distancia: deteccion?.distancia ?? ancla?.distancia,
            descartadosPorTamano: resultado.filtro.descartadosPorTamano, hito: hitoOriginal))
        if estado == .encontrado {
            // Esperando la respuesta a «¿Lo tienes?»: el estado no cambia hasta confirmar o reanudar.
        } else if arbitro.guiandoConAncla(Date()) {
            // El punto puede seguir dentro de la imagen sin que el detector lo vea (oclusión, desenfoque).
            estado = arbitro.enInspeccion() ? .inspeccion : (ancla?.enEncuadre == true ? .guiando : .fueraDeEncuadre)
        } else if deteccion != nil {
            estado = arbitro.enInspeccion() ? .inspeccion : .guiando
        } else if !arbitro.guiandoAhora(Date()) {
            estado = .buscando
        }
    }

    /// Fusión 3D (D08): con detección y profundidad se actualiza el ancla; sin detección se avanza su
    /// caducidad. Devuelve dónde queda el ancla respecto a la cámara **actual**. Sin seguimiento fiable
    /// de ARKit las coordenadas del mundo no valen: ni se actualiza ni se guía con ella.
    private func fusionar(_ deteccion: Deteccion?, camara: PoseDeCamara?, ahora: TimeInterval) -> PosicionRelativa? {
        guard seguimientoFiable, let actual = camaraActual else { return nil }
        if let deteccion, let camara {
            anclaDeObjeto.observar(deteccion, camara: camara, session: sesion.session, ahora: ahora)
            return anclaDeObjeto.posicionRelativa(camara: actual)
        }
        if deteccion != nil { return anclaDeObjeto.posicionRelativa(camara: actual) }
        return anclaDeObjeto.seguirSinVer(camara: actual, session: sesion.session, ahora: ahora)
    }

    private func aplicar(_ decision: DecisionDeSalida) {
        haptica.aplicar(decision.haptica)
        sonora.salida = decision.sonido
        if let hito = decision.hito {
            haptica.senalar(hito)
            if sonidoActivo { sonora.senalar(hito) }
        }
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
