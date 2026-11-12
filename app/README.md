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

Pruebas (unitarias e integración con los modelos, en el simulador; ver `PRUEBAS.md`):

```bash
scripts/ejecutar_pruebas.sh       # desde la raíz del repo: todas, con cobertura por fichero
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
    │   ├── Guiado/              árbitro de salida, háptica, sonido y voz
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
| MonitorDeObstaculos + AnalisisDeObstaculos | Seguridad | Migrado de la PoC (probado en el iPhone); reglas y fallo seguro separadas de ARKit, con pruebas sobre mapas sintéticos | D01 → D09, Q01 |
| GuiaHaptica, GuiaSonora, Locutor | Guiado | Hecho: la háptica reproduce con Core Haptics el pulso repetido que decide el árbitro (toque seco = guiado, zumbido grave = obstáculo, toque sordo = sin medida fiable), intercala el aviso de precaución y da las señales de hito; la guía sonora (RF-17) emite con `AVAudioEngine` un tono estéreo con cada pulso de guiado (lado = paneo, centrado = altura) y baja el volumen mientras se habla; el locutor aplica `PoliticaDeVoz`. Los patrones se definen en `Nucleo/PatronHaptico` y `Nucleo/PatronSonoro` (puros, con pruebas). Falta ajustar los patrones con las pruebas de escenarios (V05) | D09 |
| ArbitroDeSalida, PoliticaDeVoz | Guiado | Hecho, con pruebas: decide a la vez vibración, sonido, voz y señal de hito. Peligro real > guiado > desconocido > precaución; ritmo por distancia e intensidad por centrado; la precaución se intercala en el guiado sin cortarlo; el sonido calla con peligro real; como máximo una frase de guiado cada 2 s (novedades en cuanto se puede, repetición cada 3 s) y solo el peligro interrumpe; localizado, encontrado y perdido se señalan al instante con vibración y sonido; guiado con el ancla 3D y modo inspección mínimo. Falta la geometría del plano de apoyo | D09 → D10 |
| PatronHaptico, ConfirmacionKdeN, TamanoFisico | Nucleo | Hecho, con pruebas | D01 |
| DetectorYOLOE + PreparadorDeImagen (vImage) | Percepcion | Hecho: YOLOE-26 L pal8, 25,7 MB, 13,1 ms en el iPhone | D02 |
| FiltroDeDetecciones (umbral por objeto) | Nucleo | Con pruebas; umbral común provisional 0,25 hasta calibrar | D04 |
| Fusion3D + PistaDeObjeto (Nucleo), AnclaDeObjeto (Percepcion) | Nucleo / Percepcion | Hecho, con pruebas: caja + profundidad → punto del mundo con la pose del fotograma analizado; punto suavizado, resistente a una medida suelta y que se muda si el objeto aparece 3 veces en otro sitio; `ARAnchor` para seguir las correcciones de ARKit; dirección (izquierda, delante, derecha, detrás) y distancia con el objeto fuera de la imagen; caduca a los 15 s fuera de encuadre o a los 4 s si debería verse y no se ve. Falta medir el error en el iPhone (V03) | D08 |
| DiccionarioDeConsultas | Consulta | Hecho, con pruebas: formato v2 (id, categoría), búsqueda sin tildes con sinónimos y plurales, grupos para el selector; 145 objetos generados por `modelos/diccionario/` (umbral común provisional hasta D04) | D03 |
| TokenizadorCLIP + CodificadorMobileCLIP + CodificadorConDiccionario | Consulta | Hecho, con pruebas: tokenizador BPE idéntico al de Python en 222 casos; MobileCLIP2-B pal8 (65 MB) en CPU + GPU, 20 ms por consulta en el iPhone; diccionario primero y modelo de respaldo. En el modo de pruebas, «Otro objeto (en inglés)…» | D05 |
| ReconocedorDeVozSpeech, ExtractorDeObjetoES, PlanificadorDeVoz (Consulta) + ControladorDeVoz (Interfaz) | Consulta / Interfaz | Hecho, con pruebas (extractor y planificador): Speech es-ES solo en el dispositivo, fin de frase por 1,2 s de silencio; objeto = nombre del diccionario más largo y a la izquierda; colores, tonos, tamaños, edad, forma y material traducidos con tabla («taza roja» → "red mug", vector con el codificador de respaldo); «cancela»; botón «Hablar» y Magic Tap. Banco de 50 frases de RF-01: 50/50. Falta medir el reconocimiento con voz real (V05) | D07 |
| TraductorApple | Consulta | Hecho: framework Translation en el dispositivo (sesión directa, iOS 26+); descarga única del par es→en con `translationTask` la primera vez; el objeto fuera del diccionario se traduce y su vector lo calcula el codificador de respaldo (umbral provisional, sin filtro de tamaño). Falta medir la calidad de la traducción (V02/V05) | D06 |
| RegistroDeMetricas | Datos | Contrato + implementación vacía | D12 |
| ClienteAPI, cuenta | Datos / Interfaz | Pendiente | D13 |
| CoordinadorDeBusqueda | Interfaz | Obstáculos + búsqueda por voz (D07) o con selector (modo de pruebas) + estado «fuera de encuadre» con el ancla 3D; falta la máquina de estados completa | D07–D10, D15 |
| VerificadorVisual (VLM) | futuro módulo RutaLenta | Pendiente (Should) | D14 |

## Modelos

Los modelos Core ML no se versionan. El detector (YOLOE-26 L pal8) se genera con `modelos/` y
`preparar_app.py` lo copia a `BuscaObjetos/Generado/` (ver `modelos/README.md`); el codificador de
texto MobileCLIP2-B (pal8) también: `preparar_app.py` copia los dos. Licencias en `THIRD_PARTY_LICENSES.md`.

## Cabeceras

Cada fichero fuente empieza por:

```swift
// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
```

`scripts/comprobar_cabeceras.sh` lo verifica en todo el repositorio.
