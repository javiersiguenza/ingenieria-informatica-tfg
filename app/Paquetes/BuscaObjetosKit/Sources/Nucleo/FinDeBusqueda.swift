// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Fin de la búsqueda (D15). La búsqueda **solo termina cuando el usuario lo confirma** («Lo tengo»,
// Magic Tap tras la pregunta o la voz) o cuando se agota el tiempo máximo; la app nunca la da por
// terminada sola. Este vigilante, lógica pura con el reloj inyectado, decide cuándo **preguntar**
// «¿Lo tienes?» y pausar el guiado, a partir de dos indicios de que la mano ha llegado al objeto:
//
//   1. Oclusión al alcance: el objeto se veía a menos de `distanciaAlcance` y deja de verse durante
//      `tiempoOculto` mientras su punto 3D sigue dentro de la imagen y el LiDAR mide **algo más cerca**
//      que ese punto (la mano entre la cámara y el objeto). Lo que tapa tiene que aparecer como mucho
//      `ventanaTrasVerlo` después de la última vez que se vio al alcance.
//   2. Objeto desplazado: en modo inspección, el objeto se mide `medidasDesplazado` veces seguidas a
//      más de `desplazamientoMinimo` del punto donde estaba (alguien lo ha cogido o movido). La
//      referencia se fija con las primeras medidas en inspección y no se suaviza después: el ancla 3D
//      sí se suaviza y «persigue» al objeto, así que no sirve para medir el desplazamiento.
//
// Tras preguntar, si nadie confirma, el guiado se reanuda en cuanto pasa `plazoRespuesta` y el objeto
// se vuelve a ver, o al cabo de `esperaMaxima` aunque no se vea. Después se espera `pausaTrasReanudar`
// antes de volver a preguntar. No es RF-08 (guiar la mano, Won't): solo detecta el final.

import simd

/// Lo que se sabe del objeto en un fotograma procesado por el detector.
public struct ObservacionDeFin: Equatable, Sendable {
    /// El detector ha confirmado el objeto en este fotograma.
    public var visto: Bool
    /// Distancia al objeto (m): la de la detección o, sin ella, la del ancla 3D.
    public var distancia: Float?
    public var enInspeccion: Bool
    /// Punto del mundo medido en este fotograma (detección con profundidad y seguimiento fiable).
    public var punto: SIMD3<Float>?
    /// El punto 3D del objeto cae dentro de la imagen actual.
    public var anclaEnEncuadre: Bool
    /// Profundidad (a lo largo del eje de la cámara) a la que debería estar el objeto según su ancla.
    public var profundidadDelAncla: Float?
    /// Profundidad que mide el LiDAR en el píxel donde se proyecta el ancla.
    public var profundidadMedida: Float?

    public init(visto: Bool, distancia: Float? = nil, enInspeccion: Bool = false, punto: SIMD3<Float>? = nil,
                anclaEnEncuadre: Bool = false, profundidadDelAncla: Float? = nil, profundidadMedida: Float? = nil) {
        self.visto = visto
        self.distancia = distancia
        self.enInspeccion = enInspeccion
        self.punto = punto
        self.anclaEnEncuadre = anclaEnEncuadre
        self.profundidadDelAncla = profundidadDelAncla
        self.profundidadMedida = profundidadMedida
    }
}

/// Por qué la app cree que el usuario ya tiene el objeto.
public enum IndicioDeFin: String, Sendable, Equatable, CaseIterable {
    case oclusion
    case desplazado
}

public enum DecisionDeFin: Equatable, Sendable {
    case nada
    /// Preguntar «¿Lo tienes?» y pausar el guiado.
    case preguntar(IndicioDeFin)
    /// Nadie ha confirmado: se vuelve a guiar.
    case reanudar
}

public struct VigilanteDeFin: Sendable {
    public struct Ajustes: Sendable {
        /// El objeto está «al alcance de la mano» por debajo de esta distancia (m).
        public var distanciaAlcance: Float = 0.35
        /// Tiempo sin ver el objeto para considerarlo tapado (s): más que un parpadeo del detector.
        public var tiempoOculto: Double = 0.6
        /// La oclusión solo cuenta si el objeto se vio al alcance hace menos de esto (s).
        public var ventanaTrasVerlo: Double = 2.0
        /// El LiDAR debe medir al menos esto más cerca que el ancla (m): la mano delante del objeto.
        public var margenOclusion: Float = 0.05
        /// Desplazamiento respecto a la referencia que cuenta como «movido» (m).
        public var desplazamientoMinimo: Float = 0.10
        /// Un salto mayor que esto de una medida a la referencia no es una mano que coge el objeto
        /// (se desplaza poco a poco y se pregunta antes): es que la referencia estaba sobre otra cosa
        /// (un falso positivo) o se ha visto otro ejemplar. Se rehace la referencia sin preguntar (m).
        /// Añadido el 2026-11-19 tras la prueba del micrófono confundido con el ratón.
        public var saltoMaximo: Float = 0.40
        /// Medidas seguidas desplazadas para preguntar (descarta una medida suelta del LiDAR).
        public var medidasDesplazado = 3
        /// Medidas en inspección que se promedian para fijar la referencia.
        public var medidasReferencia = 3
        /// Tras preguntar, tiempo mínimo antes de reanudar aunque se vuelva a ver el objeto (s).
        public var plazoRespuesta: Double = 5
        /// Tras preguntar, se reanuda pase lo que pase al cabo de este tiempo (s).
        public var esperaMaxima: Double = 15
        /// Tras reanudar, tiempo sin volver a preguntar (s).
        public var pausaTrasReanudar: Double = 10

        public init() {}
    }

    public var ajustes: Ajustes
    /// Se ha preguntado «¿Lo tienes?» y se espera la respuesta.
    public private(set) var preguntando = false
    /// Indicio de la última pregunta (diagnóstico).
    public private(set) var ultimoIndicio: IndicioDeFin?
    /// Preguntas hechas en esta búsqueda, por indicio (diagnóstico y pruebas en el iPhone).
    public private(set) var preguntas: [IndicioDeFin: Int] = [:]

    private var inicioPregunta: Double = 0
    private var silencioHasta: Double = -.infinity
    private var ultimoVistoAlAlcance: Double = -.infinity
    /// Desde cuándo el LiDAR mide algo delante del ancla con el objeto sin detectar.
    private var tapadoDesde: Double?
    private var referencia: SIMD3<Float>?
    private var medidasParaReferencia: [SIMD3<Float>] = []
    private var vecesDesplazado = 0

    public init(ajustes: Ajustes = Ajustes()) { self.ajustes = ajustes }

    /// Resultado del detector en un fotograma (con o sin objeto).
    public mutating func observar(_ o: ObservacionDeFin, ahora: Double) -> DecisionDeFin {
        if preguntando {
            let espera = ahora - inicioPregunta
            if (o.visto && espera >= ajustes.plazoRespuesta) || espera >= ajustes.esperaMaxima {
                reanudar(ahora: ahora)
                return .reanudar
            }
            return .nada
        }
        let indicio = o.visto ? alVer(o, ahora: ahora) : alNoVer(o, ahora: ahora)
        guard let indicio, ahora >= silencioHasta else { return .nada }
        preguntando = true
        inicioPregunta = ahora
        ultimoIndicio = indicio
        preguntas[indicio, default: 0] += 1
        return .preguntar(indicio)
    }

    /// El usuario dice que no lo tiene: se vuelve a guiar ya.
    public mutating func negar(ahora: Double) {
        guard preguntando else { return }
        reanudar(ahora: ahora)
    }

    public mutating func reiniciar() {
        self = VigilanteDeFin(ajustes: ajustes)
    }

    // MARK: - Indicios

    private mutating func alVer(_ o: ObservacionDeFin, ahora: Double) -> IndicioDeFin? {
        tapadoDesde = nil
        if let d = o.distancia, d < ajustes.distanciaAlcance { ultimoVistoAlAlcance = ahora }
        guard o.enInspeccion, let punto = o.punto else {
            if !o.enInspeccion { olvidarReferencia() }
            return nil
        }
        guard let referencia else {
            medidasParaReferencia.append(punto)
            if medidasParaReferencia.count >= ajustes.medidasReferencia {
                referencia = medidasParaReferencia.reduce(.zero, +) / Float(medidasParaReferencia.count)
                medidasParaReferencia = []
            }
            return nil
        }
        let desplazamiento = simd_distance(punto, referencia)
        if desplazamiento > ajustes.saltoMaximo {
            olvidarReferencia()
            medidasParaReferencia = [punto]
            return nil
        }
        vecesDesplazado = desplazamiento > ajustes.desplazamientoMinimo ? vecesDesplazado + 1 : 0
        guard vecesDesplazado >= ajustes.medidasDesplazado else { return nil }
        // Se pregunta una vez por desplazamiento: la nueva posición pasa a ser la referencia.
        self.referencia = punto
        vecesDesplazado = 0
        return .desplazado
    }

    private mutating func alNoVer(_ o: ObservacionDeFin, ahora: Double) -> IndicioDeFin? {
        guard o.anclaEnEncuadre, let esperada = o.profundidadDelAncla, let medida = o.profundidadMedida,
              medida < esperada - ajustes.margenOclusion else {
            tapadoDesde = nil
            return nil
        }
        // Algo tapa el objeto: tiene que empezar poco después de verlo al alcance y durar.
        let desde = tapadoDesde ?? ahora
        tapadoDesde = desde
        guard desde - ultimoVistoAlAlcance <= ajustes.ventanaTrasVerlo,
              ahora - desde >= ajustes.tiempoOculto else { return nil }
        // Una sola pregunta por oclusión: hay que volver a verlo al alcance para otra.
        ultimoVistoAlAlcance = -.infinity
        return .oclusion
    }

    private mutating func olvidarReferencia() {
        referencia = nil
        medidasParaReferencia = []
        vecesDesplazado = 0
    }

    private mutating func reanudar(ahora: Double) {
        preguntando = false
        silencioHasta = ahora + ajustes.pausaTrasReanudar
        tapadoDesde = nil
        ultimoVistoAlAlcance = -.infinity
        olvidarReferencia()
    }
}

/// Tiempo máximo de una búsqueda y frases del final (D15).
public enum FinDeBusqueda {
    /// Pasado este tiempo sin confirmación, la búsqueda termina con resultado «tiempo» (s).
    /// Revisable en V05.
    public static let tiempoMaximo: Double = 180

    public static func fraseConfirmado(nombre: String) -> String {
        "Hecho. Búsqueda de \(nombre) terminada."
    }

    public static func fraseTiempoAgotado(nombre: String) -> String {
        "No he encontrado \(nombre) en \(Int(tiempoMaximo / 60)) minutos. Búsqueda terminada; puedes volver a pedirlo."
    }

    /// Respuesta cuando el usuario dice que lo que tiene delante no es el objeto (sitio descartado).
    /// Tras el primer rechazo de una búsqueda sin atributos se sugiere describirlo con lo que una
    /// persona ciega puede saber por el tacto; el color, solo si lo sabe.
    public static func fraseRechazo(nombre: String, primero: Bool, conAtributos: Bool) -> String {
        let base = "Vale, ese no era. Sigo buscando \(nombre)."
        guard primero, !conAtributos else { return base }
        return base + " Si me dices cómo es, lo distinguiré mejor: su tamaño, su material o su forma, y el color si lo sabes. Por ejemplo: \(nombre) de plástico, el pequeño."
    }

    /// Segundos tras terminar una búsqueda como encontrada en los que «no es esto» la retoma.
    public static let plazoParaRetomar: Double = 30

    public static func fraseRetomar(nombre: String) -> String {
        "Vale, ese no era. Retomo la búsqueda de \(nombre)."
    }

    /// La primera pregunta de cada búsqueda explica cómo responder; las demás son cortas.
    public static func frasePregunta(primera: Bool) -> String {
        primera ? "¿Lo tienes? Toca dos veces y responde: sí, todavía no, o no es esto." : "¿Lo tienes?"
    }
}
