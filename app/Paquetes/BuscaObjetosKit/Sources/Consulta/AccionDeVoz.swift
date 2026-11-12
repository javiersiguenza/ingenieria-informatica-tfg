// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Qué hacer con lo que ha dicho el usuario y qué responderle (D07). Lógica pura, separada del
// coordinador para probarla sin micrófono.

/// Acción que resulta de una frase.
public enum AccionDeVoz: Equatable, Sendable {
    case cancelar
    /// Objeto del diccionario sin atributos: vector precalculado, instantáneo.
    case buscarEnDiccionario(nombre: String, dicho: String)
    /// Objeto del diccionario con atributos ("red mug"): vector con el codificador de respaldo,
    /// conservando el rango de tamaño del objeto base.
    case buscarConAtributos(textoIngles: String, nombreBase: String, dicho: String)
    /// No se entiende la frase o el objeto no está en el diccionario: solo se responde.
    case responder(String)

    /// Frase que se dice al usuario además de «Buscando…» (nil si no hace falta).
    public var aviso: String? {
        if case .responder(let texto) = self { return texto }
        return nil
    }
}

public enum PlanificadorDeVoz {
    /// - Parameter codificadorListo: si el codificador de respaldo está cargado (los atributos lo necesitan).
    /// - Returns: la acción y, si se ha descartado parte de la frase, una aclaración para el usuario.
    public static func accion(para intencion: IntencionDeVoz, codificadorListo: Bool) -> (AccionDeVoz, aclaracion: String?) {
        switch intencion {
        case .cancelar:
            return (.cancelar, nil)
        case .noEntendida:
            return (.responder("No te he entendido. Di, por ejemplo: dónde están mis gafas."), nil)
        case .buscar(let p):
            guard let base = p.nombreDiccionario else {
                // La traducción de objetos fuera del diccionario llega con D06.
                return (.responder("Todavía no sé buscar \(p.frase). Prueba a decirlo de otra forma."), nil)
            }
            let ignorado = p.sinTraducir.isEmpty ? nil : "No he entendido \(p.sinTraducir.joined(separator: " ")); busco sin ese detalle."
            if p.esSoloDiccionario {
                return (.buscarEnDiccionario(nombre: base, dicho: p.frase), ignorado)
            }
            guard codificadorListo, let ingles = p.textoIngles else {
                return (.buscarEnDiccionario(nombre: base, dicho: base),
                        "Aún estoy cargando el modelo de descripciones; de momento busco \(base) sin los detalles.")
            }
            return (.buscarConAtributos(textoIngles: ingles, nombreBase: base, dicho: p.frase), ignorado)
        }
    }
}
