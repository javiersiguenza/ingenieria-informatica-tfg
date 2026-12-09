// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Medición de resistencia en el dispositivo (V01), con el argumento de arranque
// `-MedirResistencia N [-ObjetoDeMedida nombre]`: busca el objeto durante N minutos, en tramos de un
// minuto, con todo lo que funciona en una búsqueda real (detector, obstáculos, vibración, sonido y
// voz). Al final de cada tramo anota los fotogramas por segundo y las latencias del tramo, el
// estado térmico, la batería y la memoria, lo escribe en la consola y actualiza un fichero JSON en
// Documents. Con el teléfono apoyado y la cámara hacia el objeto no hace falta tocarlo.

import Datos
import Foundation
import UIKit
import Verificacion

@MainActor
final class MedidorDeResistencia {
    static let segundosPorTramo = 60
    private let coordinador: CoordinadorDeBusqueda

    init(coordinador: CoordinadorDeBusqueda) { self.coordinador = coordinador }

    func medir(minutos: Int, objeto: String) async {
        guard let metricas = coordinador.metricasLocales else { print("[medida resistencia] sin registro de métricas"); return }
        // Espera a la cámara; el diccionario ya está cargado al llegar aquí.
        for _ in 0..<50 where coordinador.sesionAR?.currentFrame == nil { try? await Task.sleep(for: .milliseconds(200)) }
        guard coordinador.sesionAR?.currentFrame != nil else { print("[medida resistencia] sin cámara"); return }
        guard coordinador.diccionarioCargado?.consulta(para: objeto) != nil else {
            print("[medida resistencia] «\(objeto)» no está en el diccionario"); return
        }
        UIDevice.current.isBatteryMonitoringEnabled = true
        // -SinComprobacion: la misma medición sin la comprobación con el modelo de visión, para
        // separar lo que aporta al calentamiento. No toca lo guardado en Ajustes.
        let comprobacionPrevia = coordinador.verificacionAutomatica
        if ProcessInfo.processInfo.arguments.contains("-SinComprobacion") { coordinador.verificacionAutomatica = false }
        defer { coordinador.verificacionAutomatica = comprobacionPrevia }
        // Los tramos no son intentos de la evaluación: se guardan sin escenario.
        let escenario = metricas.escenario
        metricas.elegirEscenario(nil)
        defer { metricas.elegirEscenario(escenario) }

        let info = Bundle.main.infoDictionary
        var informe = InformeDeResistencia(
            inicio: Date(), dispositivo: Self.modelo(), sistema: UIDevice.current.systemVersion,
            versionApp: "\(info?["CFBundleShortVersionString"] as? String ?? "0") (\(info?["CFBundleVersion"] as? String ?? "0"))",
            objeto: objeto, segundosPorTramo: Self.segundosPorTramo,
            comprobacionAutomatica: coordinador.verificacionAutomatica)
        let carpeta = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let inicio = RegistroDeMetricasLocal.segundosContinuos()
        print("[medida resistencia] \(informe.dispositivo) · iOS \(informe.sistema) · «\(objeto)» · \(minutos) min")
        informe.muestras.append(muestra(segundo: 0, tramo: nil))
        imprimir(informe.muestras[0])

        for _ in 0..<max(1, minutos) {
            coordinador.buscar(objeto)
            try? await Task.sleep(for: .seconds(Self.segundosPorTramo))
            coordinador.cancelar()
            await metricas.esperarGuardado()
            let segundo = Int((RegistroDeMetricasLocal.segundosContinuos() - inicio).rounded())
            let m = muestra(segundo: segundo, tramo: metricas.ultimaSesion)
            informe.muestras.append(m)
            imprimir(m)
            try? informe.escribir(en: carpeta)
        }
        print(String(format: "[medida resistencia] FIN peor estado térmico %@ · batería %@ puntos/h · fps final/inicial %@ · %@",
                     informe.peorEstadoTermico ?? "?",
                     informe.bateriaPorHora.map { String(format: "%.1f", $0) } ?? "n/d",
                     informe.fpsFinalFrenteAInicial.map { String(format: "%.2f", $0) } ?? "n/d",
                     InformeDeResistencia.nombreDeFichero(fecha: informe.inicio)))
    }

    private func muestra(segundo: Int, tramo: SesionDeMetricas?) -> MuestraDeResistencia {
        let dispositivo = UIDevice.current
        let nivel = dispositivo.batteryLevel
        return MuestraDeResistencia(
            segundo: segundo, estadoTermico: Self.estadoTermico(),
            bateria: nivel >= 0 ? Double(nivel) : nil,
            enchufado: dispositivo.batteryState == .charging || dispositivo.batteryState == .full,
            memoriaMB: VerificadorMLX.memoriaDelProcesoMB(), tramo: tramo)
    }

    private func imprimir(_ m: MuestraDeResistencia) {
        func n(_ v: Double?, _ formato: String) -> String { v.map { String(format: formato, $0) } ?? "n/d" }
        print("[medida resistencia] t=\(m.segundo) s · térmico \(m.estadoTermico) · batería \(n(m.bateria.map { $0 * 100 }, "%.0f")) %"
              + (m.enchufado ? " (enchufado)" : "")
              + " · \(n(m.fps, "%.1f")) fot/s · señal p50 \(n(m.totalP50Ms, "%.0f")) ms, p95 \(n(m.totalP95Ms, "%.0f")) ms"
              + " · detector p50 \(n(m.detectorP50Ms, "%.1f")) ms · memoria \(n(m.memoriaMB, "%.0f")) MB")
    }

    static func estadoTermico() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "desconocido"
        }
    }

    /// Identificador del modelo («iPhone15,3»).
    static func modelo() -> String {
        var sistema = utsname()
        uname(&sistema)
        return withUnsafeBytes(of: &sistema.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
