// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Planos horizontales que ARKit tiene reconocidos en cada momento (mesas, encimeras, asientos,
// suelo). El modo inspección (RF-18, D10) busca entre ellos el que está debajo del objeto. Esta clase
// solo adapta ARKit; la geometría está en Nucleo/ApoyoDelObjeto.

import ARKit
import Nucleo

extension PlanoHorizontal {
    /// El rectángulo de un `ARPlaneAnchor` está centrado en `center` y girado `rotationOnYAxis`
    /// respecto a los ejes del ancla.
    public init(_ ancla: ARPlaneAnchor) {
        let extension_ = ancla.planeExtent
        var centro = matrix_identity_float4x4
        centro.columns.3 = SIMD4<Float>(ancla.center, 1)
        let giro = simd_float4x4(simd_quatf(angle: extension_.rotationOnYAxis, axis: SIMD3<Float>(0, 1, 0)))
        self.init(transformacion: ancla.transform * centro * giro, ancho: extension_.width, largo: extension_.height)
    }
}

@MainActor
public final class PlanosHorizontales {
    private var planos: [UUID: PlanoHorizontal] = [:]

    public init() {}

    public var todos: [PlanoHorizontal] { Array(planos.values) }

    /// Anclas nuevas o actualizadas por ARKit.
    public func actualizar(con anclas: [ARAnchor]) {
        for ancla in anclas {
            guard let plano = ancla as? ARPlaneAnchor, plano.alignment == .horizontal else { continue }
            if case .ceiling = plano.classification { continue }
            planos[plano.identifier] = PlanoHorizontal(plano)
        }
    }

    /// ARKit retira un plano al fusionarlo con otro.
    public func retirar(_ anclas: [ARAnchor]) {
        for ancla in anclas { planos[ancla.identifier] = nil }
    }
}
