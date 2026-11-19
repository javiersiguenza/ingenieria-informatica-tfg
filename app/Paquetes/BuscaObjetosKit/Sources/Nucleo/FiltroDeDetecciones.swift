// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Filtro en cadena de RF-16 (AD-07): umbral del objeto → tamaño físico con LiDAR → confirmación
// k de n fotogramas. Lógica pura: la medida de distancia y tamaño la inyecta quien tiene el fotograma.
//
// Histéresis (2026-11-19, tras una prueba en el escritorio: un micrófono negro puntuó 0,128 como
// «ratón», con umbral calibrado 0,115, y la app guio hacia él): para LOCALIZAR el objeto se exige
// más que para SEGUIRLO. Sin objeto localizado, cada candidato debe superar `factorInicio` × umbral y
// confirmarse en 5 de 8 fotogramas; una vez localizado vale el umbral calibrado con 3 de 5. Si se
// pierde (ningún acierto en la ventana de seguimiento), se vuelve a exigir lo de inicio. Con los datos
// de calibración (COCO/LVIS, 140 objetos) el factor 1,5 baja las alarmas falsas por fotograma del
// 1,6 % al 0,9 % y la exhaustividad por fotograma de 0,565 a 0,478, solo al localizar.
// Valores revisables en V05.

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
    /// Candidatos por encima del umbral ignorados por caer en un sitio que el usuario rechazó.
    public var descartadosPorSitio: Int

    public init(deteccion: Deteccion?, mejorPuntuacion: Float, descartadosPorTamano: Int, descartadosPorSitio: Int = 0) {
        self.deteccion = deteccion
        self.mejorPuntuacion = mejorPuntuacion
        self.descartadosPorTamano = descartadosPorTamano
        self.descartadosPorSitio = descartadosPorSitio
    }
}

public struct FiltroDeDetecciones: Sendable {
    /// Cuántos candidatos, de mayor a menor puntuación, se revisan como máximo por fotograma.
    public let maximoRevisados: Int
    /// Multiplica el umbral del objeto mientras no está localizado.
    public let factorInicio: Float
    private var inicio: ConfirmacionKdeN
    private var seguimiento: ConfirmacionKdeN
    /// El objeto está localizado: se sigue con el umbral calibrado.
    public private(set) var localizado = false

    /// - Parameters:
    ///   - inicio: k de n para localizar (por defecto 5 de 8).
    ///   - seguimiento: k de n mientras se sigue (por defecto 3 de 5).
    public init(inicio: (minimo: Int, ventana: Int) = (5, 8), seguimiento: (minimo: Int, ventana: Int) = (3, 5),
                factorInicio: Float = 1.5, maximoRevisados: Int = 30) {
        self.inicio = ConfirmacionKdeN(minimo: inicio.minimo, ventana: inicio.ventana)
        self.seguimiento = ConfirmacionKdeN(minimo: seguimiento.minimo, ventana: seguimiento.ventana)
        self.factorInicio = factorInicio
        self.maximoRevisados = maximoRevisados
    }

    /// Sin histéresis: el mismo umbral y el mismo k de n para localizar y para seguir.
    public init(minimo: Int, ventana: Int, maximoRevisados: Int = 30) {
        self.init(inicio: (minimo, ventana), seguimiento: (minimo, ventana), factorInicio: 1, maximoRevisados: maximoRevisados)
    }

    public mutating func reiniciar() {
        inicio.reiniciar()
        seguimiento.reiniciar()
        localizado = false
    }

    /// - Parameters:
    ///   - candidatos: en cualquier orden.
    ///   - umbral: umbral calibrado del objeto (el de seguimiento).
    ///   - medir: distancia LiDAR al centro (m) y lado mayor real (m) de un candidato; nil si no hay medida.
    ///   - descartado: el candidato (con su distancia) cae en un sitio que el usuario rechazó.
    public mutating func filtrar(_ candidatos: [Candidato], umbral: Float, rangoTamano: ClosedRange<Float>?,
                                 medir: (Candidato) -> (distancia: Float?, ladoMayor: Float?),
                                 descartado: (Candidato, Float?) -> Bool = { _, _ in false }) -> ResultadoFiltro {
        let ordenados = candidatos.sorted { $0.puntuacion > $1.puntuacion }
        let exigido = localizado ? umbral : umbral * factorInicio
        var descartados = 0, porSitio = 0
        var elegido: Deteccion?
        for c in ordenados.prefix(maximoRevisados) where c.puntuacion >= exigido {
            let medida = medir(c)
            // Sin profundidad no se puede descartar por tamaño: se acepta (el umbral ya filtró).
            if let lado = medida.ladoMayor, !TamanoFisico.esPlausible(ladoMayor: lado, rango: rangoTamano) {
                descartados += 1
                continue
            }
            if descartado(c, medida.distancia) {
                porSitio += 1
                continue
            }
            elegido = Deteccion(x: c.x, y: c.y, ancho: c.ancho, alto: c.alto, puntuacion: c.puntuacion,
                                distancia: medida.distancia)
            break
        }
        let confirmada: Bool
        if localizado {
            confirmada = seguimiento.registrar(elegido != nil)
            if !seguimiento.algunAcierto {
                // Perdido del todo: para volver a localizarlo se exige otra vez lo de inicio.
                localizado = false
                inicio.reiniciar()
            }
        } else {
            confirmada = inicio.registrar(elegido != nil)
            if confirmada {
                localizado = true
                seguimiento.reiniciar()
                for _ in 0..<seguimiento.minimo { seguimiento.registrar(true) }
            }
        }
        return ResultadoFiltro(deteccion: confirmada ? elegido : nil,
                               mejorPuntuacion: ordenados.first?.puntuacion ?? 0,
                               descartadosPorTamano: descartados, descartadosPorSitio: porSitio)
    }
}
