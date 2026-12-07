// swift-tools-version: 6.2
// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Módulos de la app (arquitectura.md §4, AD-17). Las dependencias van siempre hacia Nucleo y
// ningún módulo de dominio depende de Interfaz.

import PackageDescription

let package = Package(
    name: "BuscaObjetosKit",
    defaultLocalization: "es",
    platforms: [.iOS(.v18)],
    products: [
        .library(name: "Interfaz", targets: ["Interfaz"]),
    ],
    dependencies: [
        // Ruta lenta (D14, AD-10): modelos de visión y lenguaje con MLX (MIT) y tokenizadores de
        // Hugging Face (Apache-2.0). Versiones fijas: la evaluación de modelos/vlm se hizo con ellas.
        // Sin el rasgo FoundationModelsIntegration, que no se usa y exige iOS 27.
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", exact: "3.33.0", traits: []),
        .package(url: "https://github.com/huggingface/swift-transformers", exact: "1.4.0"),
    ],
    targets: [
        // Tipos de dominio y lógica pura (solo Foundation y simd): todo lo que se puede probar sin dispositivo.
        .target(name: "Nucleo"),
        // Una vez por búsqueda: voz → objeto → inglés → vector (D03, D05, D06, D07).
        .target(name: "Consulta", dependencies: ["Nucleo"], resources: [.copy("Recursos/clip_fusiones_bpe.txt")]),
        // Cada fotograma: sesión ARKit, detector, filtros y fusión 3D (D02, D04, D08).
        .target(name: "Percepcion", dependencies: ["Nucleo"]),
        // Cada fotograma: obstáculos con LiDAR y fallo seguro (RF-06).
        .target(name: "Seguridad", dependencies: ["Nucleo"]),
        // Árbitro de salida, háptica y voz (D09, D10).
        .target(name: "Guiado", dependencies: ["Nucleo"]),
        // Métricas locales y cliente de la API (D12, D13).
        .target(name: "Datos", dependencies: ["Nucleo"]),
        // Ruta lenta bajo demanda: «¿es esto?» y descripción con un VLM en el dispositivo (D14).
        .target(name: "Verificacion", dependencies: [
            "Nucleo",
            .product(name: "MLXVLM", package: "mlx-swift-lm"),
            .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
            .product(name: "Tokenizers", package: "swift-transformers"),
        ]),
        // SwiftUI y coordinador de la búsqueda.
        .target(name: "Interfaz", dependencies: ["Nucleo", "Consulta", "Percepcion", "Seguridad", "Guiado", "Datos",
                                                 "Verificacion"]),

        .testTarget(name: "NucleoTests", dependencies: ["Nucleo"]),
        .testTarget(name: "GuiadoTests", dependencies: ["Guiado", "Nucleo"]),
        .testTarget(name: "ConsultaTests", dependencies: ["Consulta", "Nucleo"],
                    resources: [.copy("Recursos/tokens_clip.json"), .copy("Recursos/vocabulario_es.json"),
                                .copy("Recursos/banco_frases_voz.json")]),
        .testTarget(name: "PercepcionTests", dependencies: ["Percepcion", "Nucleo"]),
        .testTarget(name: "SeguridadTests", dependencies: ["Seguridad", "Nucleo"]),
        // Métricas: grabación, almacén, cola de envío y cliente (D12). El lote de contrato se compara
        // con el fichero que usan las pruebas del servidor.
        .testTarget(name: "DatosTests", dependencies: ["Datos", "Nucleo"]),
        // Ajustes de la app: lo que se guarda en el teléfono y lo que mueve la configuración remota.
        .testTarget(name: "InterfazTests", dependencies: ["Interfaz", "Datos"]),
        // Cadena completa con los modelos Core ML y fotos reales (no versionados): se omite si faltan.
        .testTarget(name: "IntegracionTests", dependencies: ["Consulta", "Percepcion", "Nucleo"]),
    ],
    swiftLanguageModes: [.v5]
)
