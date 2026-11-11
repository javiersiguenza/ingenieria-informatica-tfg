// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Punto de entrada de la app. Toda la lógica vive en los módulos de Paquetes/BuscaObjetosKit.

import Interfaz
import SwiftUI

@main
struct BuscaObjetosApp: App {
    var body: some Scene {
        WindowGroup {
            PantallaPrincipal()
        }
    }
}
