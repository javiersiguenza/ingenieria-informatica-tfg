// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Qué hacer con lo que ha dicho el usuario y qué responderle (D07). Lógica pura, separada del
// coordinador para probarla sin micrófono.

import Nucleo

/// Acción que resulta de una frase.
public enum AccionDeVoz: Equatable, Sendable {
    case cancelar
    /// Ruta lenta (D14): «¿es esto?» y «¿qué hay delante?».
    case verificar
    case describir
    /// Fin de la búsqueda (D15): «ya lo tengo» y respuesta negativa a «¿Lo tienes?».
    case confirmar
    case negar
    /// «No es esto»: descartar el sitio de lo que tiene delante y seguir buscando en otro.
    case rechazar
    /// Objeto del diccionario sin atributos: vector precalculado, instantáneo.
    case buscarEnDiccionario(nombre: String, dicho: String)
    /// Objeto del diccionario con atributos ("red mug"): vector con el codificador de respaldo,
    /// conservando el rango de tamaño del objeto base.
    case buscarConAtributos(textoIngles: String, nombreBase: String, dicho: String)
    /// Objeto del vocabulario personal (D13).
    case buscarPersonal(ObjetoPersonal)
    /// Guardar lo que se busca en el vocabulario personal con ese nombre (D13).
    case guardarComo(String)
    /// Objeto fuera del diccionario: traducir al inglés (D06) y calcular el vector con el codificador.
    case traducirYBuscar(frase: String)
    /// No se entiende la frase o no se puede buscar todavía: solo se responde.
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
        case .verificar:
            return (.verificar, nil)
        case .describir:
            return (.describir, nil)
        case .confirmar:
            return (.confirmar, nil)
        case .negar:
            return (.negar, nil)
        case .rechazar:
            return (.rechazar, nil)
        case .noEntendida:
            return (.responder("No te he entendido. Di, por ejemplo: dónde están mis gafas."), nil)
        case .guardarComo(let alias):
            return (.guardarComo(alias), nil)
        case .buscarPersonal(let objeto, let sinUsar):
            guard codificadorListo else {
                return (.responder("Aún estoy cargando el modelo para tus objetos. Inténtalo en unos segundos."), nil)
            }
            let aviso = sinUsar.isEmpty ? nil : "Busco \(objeto.alias) como lo guardaste, sin tener en cuenta: \(sinUsar.joined(separator: " "))."
            return (.buscarPersonal(objeto), aviso)
        case .buscar(let p):
            guard let base = p.nombreDiccionario else {
                // Fuera del diccionario hace falta el codificador de respaldo (D05) tras traducir (D06).
                guard codificadorListo else {
                    return (.responder("Aún estoy cargando el modelo para objetos nuevos. Inténtalo en unos segundos."), nil)
                }
                return (.traducirYBuscar(frase: p.frase), nil)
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
