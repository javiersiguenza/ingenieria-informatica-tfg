// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Qué hacer con una frase nueva según lo que se esté diciendo (RF-05, D09). Lógica pura con pruebas;
// la aplica el Locutor. Reglas:
//  - Con el micrófono abierto no se habla (el reconocedor oiría a la propia app).
//  - En silencio, cualquier frase se dice: de espaciar las frases de guiado se encarga el árbitro.
//  - Una frase más prioritaria interrumpe a la que suena; una menos prioritaria se descarta.
//  - A igual prioridad, lo rutinario no se pisa (se descarta la nueva) y las novedades y los peligros
//    sí: la información más reciente sustituye a la anterior.

public enum AccionDeVoz: Equatable, Sendable {
    case decir, interrumpirYDecir, descartar
}

public enum PoliticaDeVoz {
    /// - Parameter enCurso: prioridad de la frase que está sonando; nil si hay silencio.
    public static func accion(para nueva: PrioridadDeVoz, enCurso: PrioridadDeVoz?, enPausa: Bool = false) -> AccionDeVoz {
        if enPausa { return .descartar }
        guard let enCurso else { return .decir }
        if nueva > enCurso { return .interrumpirYDecir }
        if nueva == enCurso, nueva >= .novedad { return .interrumpirYDecir }
        return .descartar
    }
}
