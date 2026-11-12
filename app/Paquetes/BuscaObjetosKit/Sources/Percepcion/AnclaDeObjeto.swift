// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Ancla 3D del objeto buscado (RF-03, AD-08). Une la geometría pura de Nucleo/Fusion3D con ARKit:
// cada detección confirmada con profundidad se pasa a un punto del mundo y se sigue con una
// PistaDeObjeto; en ese punto se deja un ARAnchor para que, si ARKit corrige su mapa (al reconocer
// una zona ya vista), el punto se mueva con la corrección. Con el objeto fuera de la imagen, la pose
// de la cámara da su dirección y distancia en cada fotograma.

import ARKit
import Nucleo

extension PoseDeCamara {
    public init(_ frame: ARFrame) {
        let resolucion = frame.camera.imageResolution
        self.init(transformacion: frame.camera.transform, intrinsecos: frame.camera.intrinsics,
                  ancho: Float(resolucion.width), alto: Float(resolucion.height))
    }
}

@MainActor
public final class AnclaDeObjeto {
    public static let nombreDelAncla = "objeto-buscado"

    private var pista: PistaDeObjeto
    private var ancla: ARAnchor?
    private var transformacionDelAncla = matrix_identity_float4x4

    public init(ajustes: PistaDeObjeto.Ajustes = PistaDeObjeto.Ajustes()) {
        pista = PistaDeObjeto(ajustes: ajustes)
    }

    /// Punto del mundo que se sigue, si lo hay.
    public var posicion: SIMD3<Float>? { pista.posicion }

    /// Detección confirmada del objeto en un fotograma.
    /// - Parameters:
    ///   - camara: pose del fotograma **en el que se detectó** (no la actual: el detector tarda).
    ///   - session: sesión en la que se deja el ARAnchor.
    @discardableResult
    public func observar(_ deteccion: Deteccion, camara: PoseDeCamara, session: ARSession?,
                         ahora: TimeInterval) -> PistaDeObjeto.Cambio? {
        guard let profundidad = deteccion.distancia, profundidad > 0 else { return nil }
        let punto = Fusion3D.puntoEnMundo(x: deteccion.x + deteccion.ancho / 2, y: deteccion.y + deteccion.alto / 2,
                                          profundidad: profundidad, camara: camara)
        let cambio = pista.observar(punto, distanciaCamara: profundidad, ahora: ahora)
        if cambio == .creada || cambio == .reubicada { colocarAncla(en: session) }
        return cambio
    }

    /// Fotograma en el que el objeto no se ha detectado: avanza la caducidad. Devuelve dónde queda el
    /// punto respecto a la cámara actual, o nil si no hay punto o acaba de caducar.
    public func seguirSinVer(camara: PoseDeCamara, session: ARSession?, ahora: TimeInterval) -> PosicionRelativa? {
        guard let relativa = posicionRelativa(camara: camara) else { return nil }
        guard pista.avanzarSinVer(enEncuadre: relativa.enEncuadre, ahora: ahora) else {
            quitarAncla(de: session)
            return nil
        }
        return relativa
    }

    public func posicionRelativa(camara: PoseDeCamara) -> PosicionRelativa? {
        pista.posicion.map { Fusion3D.posicionRelativa(de: $0, camara: camara) }
    }

    /// Anclas que ARKit ha actualizado: si es la del objeto, el punto se corrige con ella.
    public func actualizar(con anclas: [ARAnchor]) {
        guard let ancla, let nueva = anclas.first(where: { $0.identifier == ancla.identifier }),
              nueva.transform != transformacionDelAncla else { return }
        pista.corregir(nueva.transform * transformacionDelAncla.inverse)
        transformacionDelAncla = nueva.transform
    }

    public func reiniciar(session: ARSession?) {
        pista.reiniciar()
        quitarAncla(de: session)
    }

    private func colocarAncla(en session: ARSession?) {
        quitarAncla(de: session)
        guard let session, let p = pista.posicion else { return }
        var transformacion = matrix_identity_float4x4
        transformacion.columns.3 = SIMD4<Float>(p, 1)
        let nueva = ARAnchor(name: Self.nombreDelAncla, transform: transformacion)
        session.add(anchor: nueva)
        ancla = nueva
        transformacionDelAncla = transformacion
    }

    private func quitarAncla(de session: ARSession?) {
        if let ancla { session?.remove(anchor: ancla) }
        ancla = nil
    }
}
