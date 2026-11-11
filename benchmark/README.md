# Benchmark de detectores de vocabulario abierto (tarea T03)

Proyecto desarrollado como parte del **Trabajo de Fin de Estudios del Grado en Ingeniería
Informática de UNIR**.

Compara, sin reentrenar, nueve detectores preentrenados de Ultralytics para elegir el modelo de la
app: precisión con los objetos del diccionario y latencia en Core ML en el Mac, el iPhone 14 Pro
Max (A16) y el iPad Pro (M1).

| Familia | Variantes | Codificador de texto | Licencia del detector |
|---|---|---|---|
| YOLO-World v2 (Cheng et al., 2024) | S, M, L | CLIP ViT-B/32 | GPL-3.0 (pesos de Ultralytics: AGPL-3.0) |
| YOLOE-11 (Wang et al., 2025) | S, M, L | MobileCLIP-B(LT) | AGPL-3.0 |
| YOLOE-26 | S, M, L | MobileCLIP2-B | AGPL-3.0 |

En YOLOE se usan los pesos `-seg` cargados en la arquitectura de **solo detección** (la app no
necesita máscaras). Ver `THIRD_PARTY_LICENSES.md` para las licencias de los pesos de MobileCLIP.

## Protocolo

**Precisión** (`precision_coco_lvis.py`, PyTorch FP32 en el Mac con MPS, 640 px):
- Partición `evaluacion` de COCO/LVIS (T01), que no se usa para calibrar.
- 16 objetos del diccionario («gafas negras» se excluye: comparte etiquetas con «gafas»).
- Una consulta por pasada, como en la app; vector = media normalizada de las formulaciones en
  inglés de `poc/scripts/05_vectores_consultas.py`.
- Imágenes por objeto: todas las positivas + hasta 600 negativas verificadas (semilla fija); las
  mismas para todos los modelos.
- AP50, AP50:95 (COCO, 101 puntos) y R@100 a IoU 0,5, con las reglas P/p/N de T01.

**Latencia** (Core ML FP16, entrada 640×640, vector de texto como entrada, sin NMS):
- `exportar_coreml.py` exporta los 9 modelos y comprueba Core ML frente a PyTorch.
- `latencia_mac.py` (Mac) y la app `ios/` (iPhone, iPad): carga, primera inferencia y mediana/p90
  de 100 inferencias tras 10 de calentamiento, con `computeUnits` = all, cpuAndNeuralEngine y
  cpuAndGPU; en el dispositivo, además, la ruta de la app (Vision + fotograma YCbCr 1920×1440).

## Uso

```bash
poc/.venv/bin/python benchmark/precision_coco_lvis.py     # ~1 h en un Mac M5 (los pesos se descargan solos)
poc/.venv/bin/python benchmark/exportar_coreml.py
poc/.venv/bin/python benchmark/latencia_mac.py            # con el Mac sin otra carga
cd benchmark/ios && xcodegen generate                     # abrir en Xcode y ejecutar en el dispositivo
poc/.venv/bin/python benchmark/tabla_comparativa.py       # tabla_comparativa.md + precision_latencia.png
```

En el iPhone/iPad: abrir **Benchmark TFG**, pulsar *Ejecutar benchmark* (enchufado, quieto, con la
pantalla encendida; unos minutos). El JSON queda en *Archivos › En mi iPhone › Benchmark TFG* y se
puede compartir desde la app, o copiarlo desde el Mac:

```bash
xcrun devicectl device copy from --device <UDID> --domain-type appDataContainer \
  --domain-identifier com.javiersiguenza.tfg.benchmarkmodelos --source Documents --destination benchmark/resultados/
```

Argumentos de arranque para pruebas: `-autorun YES -reps 5 -solo yoloe-26s`.

## Ficheros

```
benchmark/
├── precision_coco_lvis.py, exportar_coreml.py, latencia_mac.py, tabla_comparativa.py
├── ios/                ← app de benchmark (XcodeGen); el .xcodeproj y build/ no se versionan
├── modelos/            ← ignorado: pesos .pt, codificadores MobileCLIP y coreml/*.mlpackage
└── resultados/         ← JSON de métricas, tabla_comparativa.md y la figura (sin imágenes de datasets)
```
