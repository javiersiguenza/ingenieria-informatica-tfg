// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Textos hablados. Funciones puras para poder probarlas sin dispositivo.

public enum Formatos {
    /// Distancia en metros → texto para la voz ("40 centímetros", "1,5 metros").
    public static func distanciaHablada(_ metros: Float) -> String {
        if metros < 1 {
            return "\(max(1, Int((metros * 10).rounded())) * 10) centímetros"
        }
        let decimas = Int((metros * 10).rounded())
        return "\(decimas / 10),\(decimas % 10) metros"
    }
}
