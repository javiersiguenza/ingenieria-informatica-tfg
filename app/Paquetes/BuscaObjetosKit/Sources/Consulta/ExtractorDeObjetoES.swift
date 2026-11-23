// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// De la frase reconocida a lo que hay que buscar (RF-01, RF-15; D07): "¿Dónde está la taza roja?" →
// objeto «taza» del diccionario + atributo «roja» → consulta en inglés "red mug".
//
// Reglas, sin modelo de lenguaje: (1) órdenes de cancelar y preguntas a la ruta lenta («¿es esto?»,
// «¿qué hay delante?», D14); (2) el objeto es la coincidencia más
// larga y más a la izquierda con un nombre del diccionario (481 nombres con plurales), así el resto de
// la frase («dónde he dejado…», «por favor») no necesita una gramática completa; (3) las palabras que
// siguen al objeto (en español el adjetivo va detrás) se traducen con una tabla cerrada de colores,
// tamaños y materiales. Si el objeto no está en el diccionario se quitan las fórmulas de petición y
// los determinantes y se devuelve el resto para la traducción de D06.

import Foundation
import Nucleo

/// Nombre en español, id e inglés de un objeto: lo único del diccionario que necesita el extractor.
public struct EntradaVocabulario: Codable, Equatable, Sendable {
    public var id: String
    public var es: [String]
    public var en: String

    public init(id: String, es: [String], en: String) {
        self.id = id; self.es = es; self.en = en
    }
}

/// Lo que se ha entendido de una frase.
public enum IntencionDeVoz: Equatable, Sendable {
    case buscar(PeticionDeObjeto)
    /// Objeto del vocabulario personal (D13). `sinUsar`: detalles dichos tras el alias, que se ignoran.
    case buscarPersonal(ObjetoPersonal, sinUsar: [String])
    /// «Guárdalo como mis gafas de leer»: guardar lo que se busca en el vocabulario personal (D13).
    case guardarComo(String)
    case cancelar
    /// «¿Es esto?»: comprobar con la ruta lenta si lo detectado (o lo que hay delante) es lo buscado.
    case verificar
    /// «¿Qué hay delante?»: describir con la ruta lenta lo que enfoca la cámara.
    case describir
    /// «Ya lo tengo», «sí»: el usuario confirma que tiene el objeto (D15).
    case confirmar
    /// «No», «todavía no»: respuesta negativa a «¿Lo tienes?» (D15): aún no lo tiene, se sigue guiando.
    case negar
    /// «No es esto», «ese no es»: lo que tiene delante no es el objeto; se descarta ese sitio.
    case rechazar
    case noEntendida
}

public struct PeticionDeObjeto: Equatable, Sendable {
    /// Objeto tal como lo dijo el usuario, para hablarle ("taza roja", "destornillador").
    public var frase: String
    /// Entrada del diccionario ("taza"); nil si el objeto no está en él.
    public var idDiccionario: String?
    /// Nombre del diccionario con que coincidió ("taza"); nil si no está.
    public var nombreDiccionario: String?
    /// Atributos traducidos, ya en el orden del inglés ("red").
    public var atributosIngles: [String]
    /// Palabras que siguen al objeto y no se han podido traducir ("del coche"): se buscan sin ellas.
    public var sinTraducir: [String]
    /// Consulta en inglés completa ("red mug"); nil si el objeto no está en el diccionario (D06).
    public var textoIngles: String?

    public init(frase: String, idDiccionario: String?, nombreDiccionario: String?, atributosIngles: [String],
                sinTraducir: [String], textoIngles: String?) {
        self.frase = frase
        self.idDiccionario = idDiccionario
        self.nombreDiccionario = nombreDiccionario
        self.atributosIngles = atributosIngles
        self.sinTraducir = sinTraducir
        self.textoIngles = textoIngles
    }

    /// Solo el objeto del diccionario, sin atributos: no hace falta el codificador de respaldo.
    public var esSoloDiccionario: Bool { idDiccionario != nil && atributosIngles.isEmpty }
}

public struct ExtractorDeObjetoES: ExtractorDeObjeto, Sendable {
    /// Nombres del diccionario ya normalizados y sin determinante inicial, en tokens.
    private let nombres: [(tokens: [String], entrada: EntradaVocabulario, nombre: String)]
    private let longitudMaxima: Int
    /// Vocabulario personal del usuario (D13); lo actualiza quien escucha antes de cada frase.
    public var personales: [ObjetoPersonal] = []

    public init(vocabulario: [EntradaVocabulario]) {
        var nombres: [(tokens: [String], entrada: EntradaVocabulario, nombre: String)] = []
        for entrada in vocabulario {
            for nombre in entrada.es {
                var tokens = Self.tokens(nombre).map(\.plegado)
                while let primero = tokens.first, Self.determinantes.contains(primero), tokens.count > 1 {
                    tokens.removeFirst()
                }
                if !tokens.isEmpty { nombres.append((tokens, entrada, nombre)) }
            }
        }
        self.nombres = nombres
        longitudMaxima = nombres.map(\.tokens.count).max() ?? 0
    }

    public init(diccionario: DiccionarioDeConsultas) {
        self.init(vocabulario: diccionario.entradas.map {
            EntradaVocabulario(id: $0.id ?? $0.en, es: $0.es, en: $0.en)
        })
    }

    // MARK: - Interpretación

    public func interpretar(_ frase: String) -> IntencionDeVoz {
        let tokens = Self.tokens(frase)
        let plegados = tokens.map(\.plegado)
        if let alias = Self.aliasParaGuardar(tokens) { return .guardarComo(alias) }
        if Self.esCancelar(plegados) { return .cancelar }
        if Self.esVerificar(plegados) { return .verificar }
        if Self.esDescribir(plegados) { return .describir }
        if Self.esConfirmar(plegados) { return .confirmar }
        if Self.esRechazar(plegados) { return .rechazar }
        if Self.esNegar(plegados) { return .negar }

        let delDiccionario = coincidencia(en: plegados)
        if let personal = coincidenciaPersonal(en: plegados, original: tokens, diccionario: delDiccionario.map { ($0.0, $0.1) }) {
            return personal
        }
        if let (inicio, fin, nombre) = delDiccionario {
            let (atributos, sinTraducir, finAtributos) = Self.atributos(plegados, desde: fin, original: tokens)
            // Atributo delante del objeto («mi pequeña mochila»): poco frecuente, pero barato de cubrir.
            var previos: [Atributo] = []
            if inicio > 0, let a = Self.atributoSimple(plegados[inicio - 1]) { previos.append(a) }
            let todos = Self.ordenIngles(previos + atributos)
            let ingles = (todos.map(\.ingles) + [nombre.entrada.en]).joined(separator: " ")
            let inicioFrase = previos.isEmpty ? inicio : inicio - 1
            let dicho = tokens[inicioFrase..<finAtributos].map(\.original).joined(separator: " ")
            return .buscar(PeticionDeObjeto(frase: dicho, idDiccionario: nombre.entrada.id,
                                            nombreDiccionario: nombre.nombre, atributosIngles: todos.map(\.ingles),
                                            sinTraducir: sinTraducir, textoIngles: ingles))
        }

        // Fuera del diccionario: lo que queda tras la petición y el determinante (D06 lo traducirá).
        let resto = Self.sinPeticion(tokens)
        guard !resto.isEmpty else { return .noEntendida }
        return .buscar(PeticionDeObjeto(frase: resto.map(\.original).joined(separator: " "), idDiccionario: nil,
                                        nombreDiccionario: nil, atributosIngles: [], sinTraducir: [],
                                        textoIngles: nil))
    }

    /// Contrato `ExtractorDeObjeto`: solo el texto del objeto.
    public func extraer(de frase: String) -> String? {
        if case .buscar(let p) = interpretar(frase) { return p.frase }
        return nil
    }

    /// Coincidencia más a la izquierda y, en esa posición, la más larga (n-gramas de hasta `longitudMaxima`).
    private func coincidencia(en plegados: [String]) -> (Int, Int, (tokens: [String], entrada: EntradaVocabulario, nombre: String))? {
        for inicio in plegados.indices {
            var mejor: (Int, (tokens: [String], entrada: EntradaVocabulario, nombre: String))?
            for n in stride(from: min(longitudMaxima, plegados.count - inicio), through: 1, by: -1) {
                let trozo = Array(plegados[inicio..<inicio + n])
                if let nombre = nombres.first(where: { $0.tokens == trozo }) { mejor = (n, nombre); break }
            }
            if let (n, nombre) = mejor { return (inicio, inicio + n, nombre) }
        }
        return nil
    }

    /// El alias personal gana al diccionario si empieza antes o, en el mismo sitio, si no es más corto:
    /// con un alias «gafas», «gafas de sol» sigue siendo el objeto del diccionario. Si son iguales pero
    /// se añaden atributos («gafas rojas»), el usuario describe otro objeto y se usa el diccionario.
    private func coincidenciaPersonal(en plegados: [String], original: [Token], diccionario: (inicio: Int, fin: Int)?) -> IntencionDeVoz? {
        var mejor: (inicio: Int, n: Int, objeto: ObjetoPersonal)?
        for objeto in personales {
            let palabras = ObjetoPersonal.palabras(objeto.alias)
            guard !palabras.isEmpty, palabras.count <= plegados.count else { continue }
            for inicio in 0...(plegados.count - palabras.count)
            where Array(plegados[inicio..<inicio + palabras.count]) == palabras {
                if let m = mejor, (m.inicio, -m.n) <= (inicio, -palabras.count) { break }
                mejor = (inicio, palabras.count, objeto)
                break
            }
        }
        guard let mejor else { return nil }
        let fin = mejor.inicio + mejor.n
        let (atributos, sinTraducir, finAtributos) = Self.atributos(plegados, desde: fin, original: original)
        if let d = diccionario {
            if d.inicio < mejor.inicio || (d.inicio == mejor.inicio && d.fin > fin) { return nil }
            if d.inicio == mejor.inicio, d.fin == fin, !atributos.isEmpty { return nil }
        }
        let sinUsar = atributos.isEmpty ? sinTraducir
            : [original[fin..<finAtributos].map(\.original).joined(separator: " ")]
        return .buscarPersonal(mejor.objeto, sinUsar: sinUsar)
    }

    /// Motivo por el que un texto no sirve como nombre de un objeto personal, o nil si sirve.
    public func errorDeAlias(_ alias: String) -> String? {
        let limpio = ObjetoPersonal.limpiar(alias)
        if limpio.isEmpty { return "Escribe cómo llamas al objeto." }
        if limpio.unicodeScalars.count > ObjetoPersonal.longitudAlias { return "El nombre es demasiado largo." }
        // Tiene que poder decirse sin confundirse con una orden («sí», «para», «no es esto»…).
        guard case .buscar = ExtractorDeObjetoES(nombres: nombres, longitudMaxima: longitudMaxima).interpretar(limpio) else {
            return "No puedo usar ese nombre porque lo confundiría con una orden. Elige otro."
        }
        return nil
    }

    private init(nombres: [(tokens: [String], entrada: EntradaVocabulario, nombre: String)], longitudMaxima: Int) {
        self.nombres = nombres
        self.longitudMaxima = longitudMaxima
    }

    // MARK: - Atributos

    struct Atributo: Equatable {
        enum Clase: Int { case tamano = 0, edad, forma, tono, color, material }
        var ingles: String
        var clase: Clase
    }

    /// Lee los atributos que siguen al objeto. Devuelve los traducidos, los trozos sin traducir y dónde
    /// termina la descripción del objeto (para repetirla al usuario).
    static func atributos(_ p: [String], desde inicio: Int, original: [Token])
        -> ([Atributo], [String], Int) {
        var traducidos: [Atributo] = []
        var sinTraducir: [String] = []
        var i = inicio
        var fin = inicio
        while i < p.count {
            let palabra = p[i]
            if cortesia.contains(palabra) || (palabra == "por" && i + 1 < p.count && p[i + 1] == "favor") { break }
            if let a = atributoSimple(palabra) {
                traducidos.append(a); i += 1; fin = i; continue
            }
            // «de color rojo», «de cuero», «de cristal»
            if palabra == "de" || palabra == "del" {
                if i + 2 < p.count, p[i + 1] == "color", let a = atributoSimple(p[i + 2]) {
                    traducidos.append(a); i += 3; fin = i; continue
                }
                if i + 1 < p.count, let m = materiales[p[i + 1]] {
                    traducidos.append(Atributo(ingles: m, clase: .material)); i += 2; fin = i; continue
                }
                // Complemento que no se sabe traducir («del coche», «de mi madre»): hasta el final o la cortesía.
                var j = i + 1
                while j < p.count, !cortesia.contains(p[j]), p[j] != "por" { j += 1 }
                sinTraducir.append(original[i..<j].map(\.original).joined(separator: " "))
                i = j; fin = j; continue
            }
            if palabra == "que" { break }  // «la taza que dejé…»: oración de relativo, se ignora
            sinTraducir.append(original[i].original); i += 1; fin = i
        }
        return (traducidos, sinTraducir, fin)
    }

    static func atributoSimple(_ palabra: String) -> Atributo? {
        if let c = colores[palabra] { return Atributo(ingles: c, clase: .color) }
        if let t = tonos[palabra] { return Atributo(ingles: t, clase: .tono) }
        if let t = tamanos[palabra] { return Atributo(ingles: t, clase: .tamano) }
        if let e = edades[palabra] { return Atributo(ingles: e, clase: .edad) }
        if let f = formas[palabra] { return Atributo(ingles: f, clase: .forma) }
        return nil
    }

    /// Orden de los adjetivos en inglés: tamaño, edad, forma, tono + color, material ("small old red leather").
    static func ordenIngles(_ a: [Atributo]) -> [Atributo] {
        var vistos = Set<String>()
        return a.enumerated()
            .sorted { ($0.element.clase.rawValue, $0.offset) < ($1.element.clase.rawValue, $1.offset) }
            .map(\.element)
            .filter { vistos.insert($0.ingles).inserted }
    }

    /// Masculino, femenino y plurales a partir de la raíz («negr» → negro, negra, negros, negras).
    private static func generos(_ raiz: String, _ ingles: String) -> [(String, String)] {
        ["o", "a", "os", "as"].map { (raiz + $0, ingles) }
    }

    private static func invariable(_ singular: String, _ plural: String, _ ingles: String) -> [(String, String)] {
        [(singular, ingles), (plural, ingles)]
    }

    static let colores: [String: String] = Dictionary(uniqueKeysWithValues:
        generos("negr", "black") + generos("blanc", "white") + generos("roj", "red") + generos("amarill", "yellow")
        + generos("morad", "purple") + generos("plate", "silver") + generos("dorad", "golden")
        + generos("rosad", "pink")
        + invariable("azul", "azules", "blue") + invariable("verde", "verdes", "green")
        + invariable("gris", "grises", "gray") + invariable("marron", "marrones", "brown")
        + invariable("rosa", "rosas", "pink") + invariable("naranja", "naranjas", "orange")
        + invariable("lila", "lilas", "purple") + invariable("violeta", "violetas", "purple")
        + invariable("beige", "beiges", "beige") + invariable("celeste", "celestes", "light blue")
        + invariable("granate", "granates", "maroon") + invariable("transparente", "transparentes", "transparent")
        + invariable("turquesa", "turquesas", "turquoise"))

    /// Modifican al color y en inglés van delante: «azul oscuro» → "dark blue".
    static let tonos: [String: String] = Dictionary(uniqueKeysWithValues:
        generos("oscur", "dark") + generos("clar", "light"))

    static let tamanos: [String: String] = Dictionary(uniqueKeysWithValues:
        invariable("grande", "grandes", "big") + generos("pequen", "small") + generos("larg", "long")
        + generos("cort", "short"))

    static let edades: [String: String] = Dictionary(uniqueKeysWithValues:
        generos("viej", "old") + generos("nuev", "new"))

    static let formas: [String: String] = Dictionary(uniqueKeysWithValues:
        generos("redond", "round") + generos("cuadrad", "square"))

    /// Palabras inglesas de los atributos de las tablas («light blue» son dos).
    static let palabrasDeAtributo: Set<String> = Set(
        [colores, tonos, tamanos, edades, formas, materiales].flatMap { Array($0.values) }
            .flatMap { (ingles: String) -> [String] in ingles.components(separatedBy: " ") })

    /// Tras «de»: «la cartera de cuero» → "leather wallet".
    static let materiales: [String: String] = [
        "cuero": "leather", "piel": "leather", "metal": "metal", "madera": "wooden", "plastico": "plastic",
        "tela": "fabric", "cristal": "glass", "vidrio": "glass", "lana": "wool", "acero": "steel",
        "papel": "paper", "carton": "cardboard", "ceramica": "ceramic", "goma": "rubber", "silicona": "silicone",
    ]

    // MARK: - Petición, cortesía y cancelación

    static let determinantes: Set<String> = [
        "el", "la", "los", "las", "un", "una", "unos", "unas", "mi", "mis", "tu", "tus", "su", "sus", "lo",
        "nuestro", "nuestra", "nuestros", "nuestras", "este", "esta", "estos", "estas", "ese", "esa", "esos", "esas",
    ]

    static let cortesia: Set<String> = ["porfa", "porfavor", "gracias", "ahora", "ya", "rapido", "aqui", "otra"]

    /// Palabras de las fórmulas de petición; se quitan del principio cuando el objeto no está en el diccionario.
    static let palabrasDePeticion: Set<String> = [
        "oye", "hola", "vale", "bueno", "a", "ver", "por", "favor", "porfa", "donde", "esta", "estan", "he", "has",
        "ha", "han", "dejado", "deje", "dejaste", "puesto", "puse", "pusiste", "busca", "buscame", "buscar",
        "buscas", "encuentra", "encuentrame", "encontrar", "localiza", "localizame", "localizar", "ayudame",
        "ayudas", "me", "te", "se", "puedes", "podrias", "quiero", "necesito", "no", "encuentro", "encuentras",
        "perdido", "perdida", "perdidos", "perdidas", "visto", "sabes", "dime", "hay", "que", "mira",
        "tengo", "dejo", "quedado", "olvidado", "sido", "con", "y", "en",
    ]

    /// «Guárdalo como…», «guarda esto como…», «llámalo…»: devuelve el alias tal como se dijo.
    static func aliasParaGuardar(_ tokens: [Token]) -> String? {
        var t = tokens[...]
        while let w = t.first, ["oye", "vale", "bueno", "por", "favor", "porfa", "y"].contains(w.plegado) { t = t.dropFirst() }
        guard let verbo = t.first?.plegado else { return nil }
        t = t.dropFirst()
        if ["guarda", "guardar", "guardalo", "guardala", "guardalos", "guardalas", "guardame", "guardamelo"].contains(verbo) {
            while let w = t.first, ["esto", "eso", "este", "esta", "el", "objeto"].contains(w.plegado) { t = t.dropFirst() }
            guard t.first?.plegado == "como" else { return nil }
            t = t.dropFirst()
        } else if !["llamalo", "llamala", "llamalos", "llamalas"].contains(verbo) {
            return nil
        }
        var resto = Array(t)
        while let w = resto.last, cortesia.contains(w.plegado) || ["por", "favor"].contains(w.plegado) { resto.removeLast() }
        return resto.isEmpty ? nil : resto.map(\.original).joined(separator: " ")
    }

    static func esCancelar(_ p: [String]) -> Bool {
        let resto = p.filter { !["por", "favor", "porfa", "ya", "vale", "oye"].contains($0) }
        guard let primera = resto.first else { return false }
        let frase = resto.joined(separator: " ")
        if ["cancela", "cancelar", "cancelalo", "detente", "stop", "basta", "olvidalo", "terminar", "termina", "salir"]
            .contains(primera) && resto.count <= 3 { return true }
        return ["para", "parar", "para la busqueda", "para de buscar", "deja de buscar", "dejalo", "no busques mas",
                "no busques nada"].contains(frase)
    }

    /// Sin las muletillas del principio y del final («oye», «por favor», «ya»).
    static func nucleo(_ p: [String]) -> [String] {
        let muletillas: Set<String> = ["oye", "vale", "bueno", "por", "favor", "porfa", "ya", "ahora", "entonces", "y"]
        var r = p[...]
        while let w = r.first, muletillas.contains(w) { r = r.dropFirst() }
        while let w = r.last, muletillas.contains(w) { r = r.dropLast() }
        return Array(r)
    }

    /// «¿Es esto?», «¿es esta mi taza?», «compruébalo», «¿seguro?»: pregunta sobre lo que hay delante.
    static func esVerificar(_ p: [String]) -> Bool {
        let n = nucleo(p)
        guard let primera = n.first else { return false }
        if ["comprueba", "compruebalo", "comprobar", "verifica", "verificalo", "verificar", "confirma", "confirmalo"]
            .contains(primera) && n.count <= 4 { return true }
        if n.count >= 2, primera == "es" || primera == "son",
           ["esto", "este", "esta", "eso", "ese", "esa", "estos", "estas", "lo"].contains(n[1]) { return true }
        return [["esto", "es"], ["seguro"], ["estas", "seguro"], ["estas", "segura"], ["es", "el"], ["es", "la"]]
            .contains(n)
    }

    /// «¿Qué hay delante?», «¿qué ves?», «descríbelo», «¿qué es esto?».
    static func esDescribir(_ p: [String]) -> Bool {
        let n = nucleo(p)
        guard let primera = n.first else { return false }
        if ["describe", "describeme", "describelo", "describir", "describemelo"].contains(primera) { return true }
        guard primera == "que", n.count >= 2, n.count <= 5 else { return false }
        let frase = n.joined(separator: " ")
        return ["que hay delante", "que hay aqui", "que hay ahi", "que hay alrededor", "que hay al lado",
                "que hay en frente", "que hay enfrente", "que ves", "que estas viendo", "que tengo delante",
                "que tengo aqui", "que es esto", "que es eso", "que hay delante de mi", "que tengo delante de mi", "que tengo enfrente"]
            .contains(frase)
    }

    /// «Ya lo tengo», «los tengo», «lo he encontrado», «sí», «ya está» (D15). Solo frases completas:
    /// «no encuentro mis gafas» o «tengo que buscar las llaves» siguen siendo peticiones.
    static func esConfirmar(_ p: [String]) -> Bool {
        let n = nucleo(p.filter { $0 != "gracias" })
        let frase = n.joined(separator: " ")
        let pronombres = ["lo", "la", "los", "las"]
        var frases: Set<String> = ["si", "si si", "esta", "encontrado", "encontrada", "encontrados", "encontradas",
                                   "lo encontre", "la encontre", "los encontre", "las encontre", "tengo"]
        for pr in pronombres {
            for base in ["\(pr) tengo", "\(pr) he encontrado", "\(pr) he cogido", "\(pr) cogi"] {
                frases.formUnion([base, "si \(base)", "\(base) en la mano", "si \(base) en la mano"])
            }
        }
        return frases.contains(frase)
    }

    /// «No», «todavía no», «no lo tengo», «sigue buscando» (D15).
    static func esNegar(_ p: [String]) -> Bool {
        let frase = nucleo(p.filter { $0 != "gracias" }).joined(separator: " ")
        var frases: Set<String> = ["no", "no no", "todavia no", "aun no", "sigue", "sigue buscando", "continua",
                                   "continua buscando", "sigue guiando"]
        for pr in ["lo", "la", "los", "las"] { frases.formUnion(["no \(pr) tengo", "todavia no \(pr) tengo", "aun no \(pr) tengo"]) }
        return frases.contains(frase)
    }

    /// «No es esto», «eso no es», «ese no es», «no era eso», «es otra cosa»: lo que tiene delante (lo
    /// ha tocado) no es el objeto. Distinto de «no» / «todavía no», que solo dice que aún no lo tiene.
    static func esRechazar(_ p: [String]) -> Bool {
        let frase = nucleo(p.filter { $0 != "gracias" }).joined(separator: " ")
        let demostrativos = ["esto", "eso", "este", "ese", "esta", "esa", "aquello", "aquel", "aquella"]
        var frases: Set<String> = ["no es", "no era", "no no es", "es otra cosa", "otra cosa", "es otro objeto",
                                   "no es lo que busco", "no es lo que buscaba", "no es el", "no es la", "te equivocas",
                                   "eso no", "esto no", "no es correcto"]
        for d in demostrativos {
            frases.formUnion(["no es \(d)", "\(d) no es", "no era \(d)", "\(d) no era", "no no es \(d)",
                              "\(d) no es el", "\(d) no es la", "no es \(d) no"])
        }
        return frases.contains(frase)
    }

    /// Quita la fórmula de petición, los determinantes y la cortesía final: «busca la agenda roja por favor» → «agenda roja».
    static func sinPeticion(_ tokens: [Token]) -> [Token] {
        var t = tokens[...]
        while let primero = t.first, palabrasDePeticion.contains(primero.plegado) || determinantes.contains(primero.plegado) {
            t = t.dropFirst()
        }
        var resultado = Array(t)
        while let ultimo = resultado.last, cortesia.contains(ultimo.plegado) || ["por", "favor"].contains(ultimo.plegado) {
            resultado.removeLast()
        }
        return resultado
    }

    // MARK: - Tokens

    struct Token: Equatable {
        /// En minúsculas, con tildes ("búscame").
        var original: String
        /// Sin tildes ni mayúsculas, para comparar ("buscame").
        var plegado: String
    }

    static let espanol = Locale(identifier: "es_ES")

    static func tokens(_ frase: String) -> [Token] {
        let minusculas = frase.lowercased(with: espanol)
        let palabras = minusculas.components(separatedBy: CharacterSet.letters.union(.decimalDigits).inverted)
        return palabras.filter { !$0.isEmpty }.map {
            Token(original: $0, plegado: $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: espanol))
        }
    }
}
