// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Tiempo activo de una búsqueda. Fuera de primer plano iOS suspende la app: no hay cámara ni
// guiado, así que ese rato no cuenta ni para el tiempo máximo ni para la duración y los fotogramas
// por segundo de las métricas. Lógica pura: recibe el instante, en segundos, de un reloj que no
// retrocede y que sigue contando con el dispositivo dormido.

public struct RelojDeBusqueda: Equatable, Sendable {
    /// Fuera más de esto, la búsqueda termina como cancelada: el sitio recordado ya no es fiable (s).
    /// Revisable en V05.
    public static let esperaEnSegundoPlano: Double = 60

    private let inicio: Double
    private var fuera: Double = 0
    private var pausadoDesde: Double?

    public init(inicio: Double) { self.inicio = inicio }

    public var enPausa: Bool { pausadoDesde != nil }

    /// Segundos de búsqueda sin contar las pausas.
    public func activo(_ ahora: Double) -> Double {
        max((pausadoDesde ?? ahora) - inicio - fuera, 0)
    }

    /// Lo que queda del tiempo máximo.
    public func restante(de maximo: Double, _ ahora: Double) -> Double { max(maximo - activo(ahora), 0) }

    public mutating func pausar(_ ahora: Double) {
        if pausadoDesde == nil { pausadoDesde = ahora }
    }

    /// Vuelve a contar y devuelve cuánto ha durado la pausa (nil si no estaba en pausa).
    @discardableResult
    public mutating func reanudar(_ ahora: Double) -> Double? {
        guard let desde = pausadoDesde else { return nil }
        pausadoDesde = nil
        let pausa = max(ahora - desde, 0)
        fuera += pausa
        return pausa
    }

    public static func fraseCancelada(nombre: String) -> String {
        "He dejado de buscar \(nombre) porque la aplicación ha estado un rato en segundo plano. Puedes volver a pedirlo."
    }

    public static func fraseReanudada(nombre: String) -> String { "Sigo buscando \(nombre)" }
}
