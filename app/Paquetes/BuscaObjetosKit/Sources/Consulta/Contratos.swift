// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Cadena de la consulta, una vez por búsqueda (arquitectura.md §4): voz → objeto → inglés → vector.
// Cada pieza es un protocolo para poder probar el coordinador con dobles y cambiar la implementación.

import Nucleo

/// Voz → texto con Speech en el dispositivo (D07).
public protocol ReconocedorDeVoz: AnyObject {
    func escuchar() async throws -> String
    func cancelar()
}

/// "¿Dónde están mis gafas negras?" → "gafas negras" (D07).
public protocol ExtractorDeObjeto {
    func extraer(de frase: String) -> String?
}

/// Español → inglés: diccionario propio y, si falla, framework Translation (AD-11; D03, D06).
public protocol Traductor {
    func traducir(_ objeto: String) async throws -> String
}

/// Texto en inglés → consulta lista para el detector: diccionario de vectores y, si falla,
/// tokenizador BPE + MobileCLIP2-B en Core ML (AD-04; D03, D05).
public protocol CodificadorDeTexto {
    func consulta(para textoIngles: String, nombre: String) async throws -> ConsultaDeObjeto
}
