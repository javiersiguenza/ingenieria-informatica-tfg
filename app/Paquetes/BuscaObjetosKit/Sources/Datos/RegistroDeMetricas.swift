// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Contrato del registro de métricas por búsqueda (RF-10) que usa el coordinador. Nunca recibe
// imágenes, audio ni lo que el usuario dijo (RNF-10, RNF-12): de la consulta solo se conserva el
// origen del vector y, si es del diccionario, el nombre del objeto en inglés. La implementación
// (`RegistroDeMetricasLocal`) guarda cada búsqueda en el teléfono y, si el usuario lo activa, la
// envía a la plataforma sin relacionarla con ninguna cuenta (AD-16).

import Foundation
import Nucleo

@MainActor
public protocol RegistroDeMetricas: AnyObject {
    /// Empieza el registro de una búsqueda. Si había otra abierta, queda cancelada.
    /// - Parameter preparacion: tiempos de las etapas previas (traducción, codificador), en ms.
    func iniciarBusqueda(_ consulta: ConsultaDeObjeto, preparacion: [EtapaDeLatencia: Double])
    /// Latencia de una etapa que no va con los fotogramas del detector (p. ej. obstáculos).
    func registrarLatencia(_ etapa: EtapaDeLatencia, milisegundos: Double)
    /// Un fotograma analizado por el detector, con sus tiempos y su resultado.
    func registrarFotograma(_ medidas: MedidasDeFotograma)
    /// Cambio de nivel de obstáculo que se comunica al usuario.
    func registrarAviso(_ estado: EstadoObstaculo)
    /// Respuesta de la ruta lenta a «¿es esto?» (D14): solo el veredicto y el tiempo.
    func registrarVerificacionVisual(_ veredicto: VeredictoVisual, conDeteccion: Bool, milisegundos: Double)
    /// La app pasa a segundo plano: el reloj se para y se guarda lo registrado hasta ahora, por si
    /// iOS cierra la app. No se envía mientras siga abierta.
    func pausarBusqueda()
    func reanudarBusqueda()
    /// Espera a que termine lo que se esté guardando.
    func esperarGuardado() async
    func finalizarBusqueda(_ resultado: ResultadoBusqueda)
}

/// No registra nada (pruebas y vistas previas).
public final class RegistroDeMetricasNulo: RegistroDeMetricas {
    public nonisolated init() {}
    public func iniciarBusqueda(_ consulta: ConsultaDeObjeto, preparacion: [EtapaDeLatencia: Double]) {}
    public func registrarLatencia(_ etapa: EtapaDeLatencia, milisegundos: Double) {}
    public func registrarFotograma(_ medidas: MedidasDeFotograma) {}
    public func registrarAviso(_ estado: EstadoObstaculo) {}
    public func registrarVerificacionVisual(_ veredicto: VeredictoVisual, conDeteccion: Bool, milisegundos: Double) {}
    public func pausarBusqueda() {}
    public func reanudarBusqueda() {}
    public func esperarGuardado() async {}
    public func finalizarBusqueda(_ resultado: ResultadoBusqueda) {}
}
