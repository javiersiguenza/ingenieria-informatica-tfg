// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Sesión ARKit con profundidad LiDAR y planos (RF-03, RF-06). ARSession solo admite un delegado, así
// que este objeto lo es y reparte los fotogramas y las anclas entre sus consumidores (monitor de
// obstáculos y, desde D02, detector).

import ARKit

@MainActor
public final class SesionAR: NSObject, ARSessionDelegate {
    public private(set) weak var session: ARSession?
    /// Motivo por el que el dispositivo no puede usar la app (sin LiDAR), si lo hay.
    public private(set) var errorSoporte: String?

    private var consumidoresFotograma: [(ARFrame) -> Void] = []
    private var consumidoresAnclas: [([ARAnchor]) -> Void] = []
    private var consumidoresAnclasRetiradas: [([ARAnchor]) -> Void] = []

    public override init() { super.init() }

    /// Configuración con profundidad de escena y planos; nil si el dispositivo no tiene LiDAR.
    public func configuracion() -> ARWorldTrackingConfiguration? {
        guard ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) else {
            errorSoporte = "Este dispositivo no tiene sensor LiDAR."
            return nil
        }
        let configuracion = ARWorldTrackingConfiguration()
        configuracion.frameSemantics = [.sceneDepth, .smoothedSceneDepth]
        configuracion.planeDetection = [.horizontal, .vertical]
        return configuracion
    }

    /// Se hace delegado de la sesión (la de la vista de cámara) y la arranca.
    public func arrancar(_ session: ARSession) {
        self.session = session
        session.delegate = self
        if let configuracion = configuracion() {
            session.run(configuracion)
        }
    }

    public func pausar() { session?.pause() }

    public func alRecibirFotograma(_ consumidor: @escaping (ARFrame) -> Void) {
        consumidoresFotograma.append(consumidor)
    }

    public func alCambiarAnclas(_ consumidor: @escaping ([ARAnchor]) -> Void) {
        consumidoresAnclas.append(consumidor)
    }

    public func alRetirarAnclas(_ consumidor: @escaping ([ARAnchor]) -> Void) {
        consumidoresAnclasRetiradas.append(consumidor)
    }

    // MARK: - ARSessionDelegate (ARKit llama en la cola principal al no fijar delegateQueue)

    nonisolated public func session(_ session: ARSession, didUpdate frame: ARFrame) {
        MainActor.assumeIsolated { consumidoresFotograma.forEach { $0(frame) } }
    }

    nonisolated public func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        MainActor.assumeIsolated { consumidoresAnclas.forEach { $0(anchors) } }
    }

    nonisolated public func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        MainActor.assumeIsolated { consumidoresAnclas.forEach { $0(anchors) } }
    }

    nonisolated public func session(_ session: ARSession, didRemove anchors: [ARAnchor]) {
        MainActor.assumeIsolated { consumidoresAnclasRetiradas.forEach { $0(anchors) } }
    }
}
