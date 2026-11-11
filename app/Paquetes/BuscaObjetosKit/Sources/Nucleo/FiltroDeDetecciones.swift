// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Filtro en cadena de RF-16 (AD-07): umbral del objeto → tamaño físico con LiDAR → confirmación
// k de n fotogramas. Lógica pura: la medida de distancia y tamaño la inyecta quien tiene el fotograma.

/// Ancla del detector con su caja normalizada en la imagen vertical.
public struct Candidato: Equatable, Sendable {
    public var x, y, ancho, alto: Double
    public var puntuacion: Float

    public init(x: Double, y: Double, ancho: Double, alto: Double, puntuacion: Float) {
        self.x = x; self.y = y; self.ancho = ancho; self.alto = alto
        self.puntuacion = puntuacion
    }
}

public struct ResultadoFiltro: Equatable, Sendable {
    /// Detección confirmada (supera umbral, tamaño y k de n), si la hay.
    public var deteccion: Deteccion?
    /// Mejor puntuación del fotograma, aunque no supere el umbral (sirve para calibrar).
    public var mejorPuntuacion: Float
    /// Candidatos por encima del umbral descartados por tamaño físico imposible.
    public var descartadosPorTamano: Int

    public init(deteccion: Deteccion?, mejorPuntuacion: Float, descartadosPorTamano: Int) {
        self.deteccion = deteccion
        self.mejorPuntuacion = mejorPuntuacion
        self.descartadosPorTamano = descartadosPorTamano
    }
}

public struct FiltroDeDetecciones: Sendable {
    /// Cuántos candidatos, de mayor a menor puntuación, se revisan como máximo por fotograma.
    public let maximoRevisados: Int
    private var confirmacion: ConfirmacionKdeN

    public init(minimo: Int = 3, ventana: Int = 5, maximoRevisados: Int = 30) {
        confirmacion = ConfirmacionKdeN(minimo: minimo, ventana: ventana)
        self.maximoRevisados = maximoRevisados
    }

    public mutating func reiniciar() { confirmacion.reiniciar() }

    /// - Parameters:
    ///   - candidatos: en cualquier orden.
    ///   - medir: distancia LiDAR al centro (m) y lado mayor real (m) de un candidato; nil si no hay medida.
    public mutating func filtrar(_ candidatos: [Candidato], umbral: Float, rangoTamano: ClosedRange<Float>?,
                                 medir: (Candidato) -> (distancia: Float?, ladoMayor: Float?)) -> ResultadoFiltro {
        let ordenados = candidatos.sorted { $0.puntuacion > $1.puntuacion }
        var descartados = 0
        var elegido: Deteccion?
        for c in ordenados.prefix(maximoRevisados) where c.puntuacion >= umbral {
            let medida = medir(c)
            // Sin profundidad no se puede descartar por tamaño: se acepta (el umbral ya filtró).
            if let lado = medida.ladoMayor, !TamanoFisico.esPlausible(ladoMayor: lado, rango: rangoTamano) {
                descartados += 1
                continue
            }
            elegido = Deteccion(x: c.x, y: c.y, ancho: c.ancho, alto: c.alto, puntuacion: c.puntuacion,
                                distancia: medida.distancia)
            break
        }
        let confirmada = confirmacion.registrar(elegido != nil)
        return ResultadoFiltro(deteccion: confirmada ? elegido : nil,
                               mejorPuntuacion: ordenados.first?.puntuacion ?? 0,
                               descartadosPorTamano: descartados)
    }
}
