// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Comprobación automática al localizar (2026-11-19). La primera vez que el
// detector localiza el objeto en un sitio, el modelo de visión y lenguaje (D14) lo comprueba. Como
// ese modelo rechaza el 14 % de los objetos reales (y el 50 % de las confusiones) en los 2125 recortes
// de D14, un «no» no descarta en firme: aparta el sitio `plazoApartado` s. Si en ese tiempo no se
// localiza otra cosa, el sitio vuelve como «dudoso» y se avisa al llegar a él; así un error del modelo
// cuesta unos segundos y no la búsqueda. Cada sitio se comprueba una sola vez por búsqueda.
// Lógica pura con pruebas; las posiciones son puntos del mundo (ancla 3D). Valores
// revisables en V05.

import simd

public struct VerificacionAutomatica: Sendable {
    /// Tiempo que un sitio rechazado por el modelo queda apartado (s).
    public static let plazoApartado: Double = 20

    /// Sitios ya preguntados (con «sí», «dudoso» o devueltos tras apartarse): no se repite.
    public private(set) var comprobados = SitiosDescartados()
    /// Sitios devueltos tras apartarse: al localizar ahí se avisa de que el modelo no estaba seguro.
    public private(set) var dudosos = SitiosDescartados()
    private var apartados: [(punto: SIMD3<Float>, hasta: Double)] = []

    public init() {}

    public mutating func reiniciar() {
        comprobados.vaciar()
        dudosos.vaciar()
        apartados.removeAll()
    }

    /// Hay que preguntar al modelo antes de guiar hacia este sitio.
    public func debeComprobar(_ punto: SIMD3<Float>) -> Bool {
        !comprobados.contiene(punto) && !apartados.contains { simd_distance($0.punto, punto) < SitiosDescartados.radio }
    }

    /// El modelo dice que sí (o no está seguro): se guía sin volver a preguntar.
    public mutating func aceptar(_ punto: SIMD3<Float>) { comprobados.anadir(punto) }

    /// El modelo dice que no: el sitio se aparta durante `plazoApartado` s.
    public mutating func apartar(_ punto: SIMD3<Float>, ahora: Double) {
        apartados.append((punto, ahora + Self.plazoApartado))
    }

    /// Sitios apartados que siguen vigentes (las detecciones que caen en ellos se ignoran).
    public func apartadosVigentes(ahora: Double) -> [SIMD3<Float>] {
        apartados.filter { $0.hasta > ahora }.map(\.punto)
    }

    /// Saca los apartados vencidos y los devuelve: pasan a «dudosos» y no se vuelven a preguntar.
    public mutating func vencer(ahora: Double) -> [SIMD3<Float>] {
        let vencidos = apartados.filter { $0.hasta <= ahora }.map(\.punto)
        apartados.removeAll { $0.hasta <= ahora }
        for p in vencidos {
            comprobados.anadir(p)
            dudosos.anadir(p)
        }
        return vencidos
    }

    public func esDudoso(_ punto: SIMD3<Float>) -> Bool { dudosos.contiene(punto) }

    // MARK: - Frases

    public static func fraseComprobando() -> String { "Creo que lo veo. Lo compruebo, un momento." }

    /// - Parameter direccion: dónde está, para seguir sin esperar a la siguiente frase de guiado.
    public static func fraseConfirmado(nombre: String, direccion: Direccion? = nil) -> String {
        "Sí, parece \(nombre)" + (direccion.map { ", \($0.hablada)." } ?? ".")
    }

    public static func fraseApartado(nombre: String) -> String {
        "He visto algo, pero no parece \(nombre). Sigo buscando en otro sitio."
    }

    public static func fraseDudoso(nombre: String) -> String {
        "No estoy seguro de que sea \(nombre). Compruébalo con la mano."
    }

    public static func fraseVuelta(nombre: String) -> String {
        "No he encontrado otra cosa. Vuelvo a tener en cuenta lo que vi antes: puede que sí sea \(nombre)."
    }

    public static func fraseLlegadaADudoso(nombre: String) -> String {
        "Esto es lo que vi antes. No estaba seguro de que sea \(nombre): compruébalo con la mano."
    }
}
