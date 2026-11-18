// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Ruta lenta (RF-07, AD-10; D14): qué se le pregunta al modelo de visión y lenguaje, qué parte del
// fotograma ve y cómo se interpreta y se dice su respuesta. Lógica pura: el modelo vive en el
// módulo Verificacion y aquí no hace falta para probar nada.
//
// La pregunta y el recorte son los mismos que se usaron para elegir el modelo con datos públicos
// (modelos/vlm/evaluar_vlm.py, recortes de preparar_verificacion.py): 50 % de margen por lado
// alrededor de la caja del detector. Si se cambian aquí, hay que repetir esa evaluación.

/// Respuesta del modelo a una pregunta de sí o no.
public enum VeredictoVisual: String, Sendable, Equatable, CaseIterable {
    case si, no
    /// La respuesta no empieza por «yes» ni por «no» (o el modelo ha fallado).
    case dudoso
}

/// Rectángulo en coordenadas normalizadas de la imagen vertical (origen arriba a la izquierda).
public struct RegionNormalizada: Equatable, Sendable {
    public var x, y, ancho, alto: Double

    public init(x: Double, y: Double, ancho: Double, alto: Double) {
        self.x = x; self.y = y; self.ancho = ancho; self.alto = alto
    }

    public static let completa = RegionNormalizada(x: 0, y: 0, ancho: 1, alto: 1)

    /// El mismo rectángulo en píxeles de Core Image (origen abajo a la izquierda) para una imagen
    /// vertical de `ancho` × `alto` píxeles.
    public func enPixelesCoreImage(ancho: Double, alto: Double) -> (x: Double, y: Double, ancho: Double, alto: Double) {
        (x * ancho, (1 - y - self.alto) * alto, self.ancho * ancho, self.alto * alto)
    }
}

public enum PreguntaVisual {
    /// Margen que se añade a cada lado de la caja del detector, en proporción a su lado.
    public static let margen = 0.5
    /// Lado mínimo del recorte, en proporción al lado menor de la imagen: una caja diminuta ampliada
    /// a la entrada del modelo no se reconoce (en la evaluación el mínimo era 128 px de ~640).
    public static let ladoMinimo = 0.2
    /// Sin detección se mira el centro de la imagen, donde apunta el móvil («¿es esto?»).
    public static let centro = RegionNormalizada(x: 0.2, y: 0.25, ancho: 0.6, alto: 0.5)
    /// Respuesta de sí o no: bastan unos pocos tokens.
    public static let tokensVerificacion = 3
    /// Descripción en una frase corta.
    public static let tokensDescripcion = 48

    /// Pregunta sobre la detección actual (la misma de la evaluación) o, sin detección, sobre lo que
    /// hay delante del móvil.
    public static func verificacion(objetoIngles: String, hayDeteccion: Bool) -> String {
        hayDeteccion
            ? "Is this a \(objetoIngles)? Answer yes or no."
            : "Is there a \(objetoIngles) in this image? Answer yes or no."
    }

    public static let descripcion =
        "Describe in one short sentence the main object in the center of this image and what is next to it."

    /// Parte de la imagen que ve el modelo: la caja con margen, cuadrada si cabe, o el centro.
    /// - Parameter aspecto: ancho / alto de la imagen vertical (≈ 0,75 en el iPhone).
    public static func region(para deteccion: Deteccion?, aspecto: Double = 0.75) -> RegionNormalizada {
        guard let d = deteccion, d.ancho > 0, d.alto > 0 else { return centro }
        // Lado mínimo en cada eje según el lado menor (el ancho, en vertical).
        let minAncho = ladoMinimo, minAlto = ladoMinimo * aspecto
        let ancho = min(max(d.ancho * (1 + 2 * margen), minAncho), 1)
        let alto = min(max(d.alto * (1 + 2 * margen), minAlto), 1)
        let cx = d.x + d.ancho / 2, cy = d.y + d.alto / 2
        // Se desplaza para que quede dentro de la imagen sin encogerla.
        let x = min(max(cx - ancho / 2, 0), 1 - ancho)
        let y = min(max(cy - alto / 2, 0), 1 - alto)
        return RegionNormalizada(x: x, y: y, ancho: ancho, alto: alto)
    }

    /// Primera palabra de la respuesta: «Yes.», «no», «**Yes**»…
    public static func veredicto(de respuesta: String) -> VeredictoVisual {
        let sobrante = Set("\"'*.,:;!-¡¿?()[] \n\t")
        let primera = respuesta.lowercased()
            .split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
            .lazy.map { String($0.filter { !sobrante.contains($0) }) }
            .first { !$0.isEmpty }
        switch primera {
        case "yes": return .si
        case "no": return .no
        default: return .dudoso
        }
    }

    /// Lo que se le dice al usuario. Sin artículo para el objeto: el diccionario no tiene género.
    public static func frase(_ veredicto: VeredictoVisual, hayDeteccion: Bool) -> String {
        switch (veredicto, hayDeteccion) {
        case (.si, true): return "Sí, parece que es lo que buscas."
        case (.si, false): return "Sí, creo que lo que buscas está delante."
        case (.no, true): return "No, no parece lo que buscas. Sigo buscando."
        case (.no, false): return "No lo veo delante. Sigo buscando."
        case (.dudoso, _): return "No estoy seguro. Acércate un poco y vuelve a preguntar."
        }
    }
}
