# App iOS — BuscaObjetos

App definitiva del TFG (Grado en Ingeniería Informática, UNIR). Sustituye a la prueba de concepto de
`poc/ios/`, que queda congelada como referencia (AD-17). Licencia: AGPL-3.0-only (ver `LICENSE`).

## Requisitos

- Xcode 16 o posterior, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
- iPhone o iPad con LiDAR e **iOS 18** o posterior (AD-18). En el simulador compila pero no hay
  cámara ni profundidad.
- Firma con cuenta gratuita de Apple (equipo personal); la instalación caduca a los 7 días.

## Compilar e instalar

```bash
cd app
xcodegen generate                 # genera BuscaObjetos.xcodeproj (no se versiona)
open BuscaObjetos.xcodeproj       # elegir el iPhone y pulsar Run
```

Pruebas unitarias (lógica pura, en el simulador):

```bash
cd app/Paquetes/BuscaObjetosKit
xcodebuild test -scheme BuscaObjetosKit -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

## Estructura

```
app/
├── project.yml                  proyecto XcodeGen (target de la app, iOS 18)
├── BuscaObjetos/                solo el punto de entrada (@main)
└── Paquetes/BuscaObjetosKit/    paquete Swift con los módulos
    ├── Sources/
    │   ├── Nucleo/              tipos de dominio y lógica pura (sin ARKit ni hardware)
    │   ├── Consulta/            voz → objeto → inglés → vector
    │   ├── Percepcion/          sesión ARKit, detector, filtros, fusión 3D
    │   ├── Seguridad/           monitor de obstáculos con LiDAR (fallo seguro)
    │   ├── Guiado/              árbitro de salida, háptica y voz
    │   ├── Datos/               métricas locales y cliente de la API
    │   └── Interfaz/            SwiftUI y coordinador de la búsqueda
    └── Tests/                   pruebas con Swift Testing
```

Regla de dependencias: todos los módulos dependen de `Nucleo`; solo `Interfaz` depende del resto, y
ningún módulo de dominio depende de `Interfaz` (arquitectura.md §4). La lógica que se puede probar
sin dispositivo (patrón háptico, confirmación k de n, tamaño físico, árbitro, diccionario) está
separada del código que usa ARKit, Core Haptics o AVFoundation.

## Estado de los componentes

| Componente | Módulo | Estado | Tarea |
|---|---|---|---|
| SesionAR | Percepcion | Hecho (reparte fotogramas y anclas) | D01 |
| MonitorDeObstaculos | Seguridad | Migrado de la PoC (probado en el iPhone) | D01 → D09 |
| GuiaHaptica, Locutor | Guiado | Migrados de la PoC | D01 → D09 |
| ArbitroDeSalida | Guiado | Reglas de la PoC, con pruebas; falta guiado continuo y modo inspección | D09, D10 |
| PatronHaptico, ConfirmacionKdeN, TamanoFisico | Nucleo | Hecho, con pruebas | D01 |
| DetectorDeObjetos | Percepcion | Contrato + sustituto sin modelo | D02 |
| FiltroDeDetecciones (umbral por objeto) | Percepcion | Piezas en Nucleo; falta umbral calibrado | D04 |
| Fusion3D | Percepcion | Pendiente | D08 |
| DiccionarioDeConsultas | Consulta | Formato y carga, con pruebas; faltan los datos | D03 |
| Codificador, Traductor, Voz, Extractor | Consulta | Contratos | D05, D06, D07 |
| RegistroDeMetricas | Datos | Contrato + implementación vacía | D12 |
| ClienteAPI, cuenta | Datos / Interfaz | Pendiente | D13 |
| CoordinadorDeBusqueda | Interfaz | Bucle de obstáculos; falta la máquina de estados completa | D07–D10 |
| VerificadorVisual (VLM) | futuro módulo RutaLenta | Pendiente (Should) | D14 |

## Modelos

Los modelos Core ML (YOLOE-26 L, MobileCLIP2-B) no se versionan: se generan con los scripts de
`benchmark/` y `modelos/` y se añaden al proyecto en D02 y D05. Licencias en `THIRD_PARTY_LICENSES.md`.

## Cabeceras

Cada fichero fuente empieza por:

```swift
// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
```

`scripts/comprobar_cabeceras.sh` lo verifica en todo el repositorio.
