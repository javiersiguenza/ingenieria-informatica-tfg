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

## Resultados (2026-11-11)

Tablas completas en [`resultados/tabla_comparativa.md`](resultados/tabla_comparativa.md) y figura
en `resultados/precision_latencia.png`. Latencia en ms: mediana con `computeUnits = .all`; en el
iPhone y el iPad, media de dos pasadas (orden directo e inverso).

| Modelo | mAP50 | mAP50:95 | Core ML (MB) | iPhone 14 Pro Max | iPad Pro M1 | Ruta de la app (Vision), iPhone |
|---|--:|--:|--:|--:|--:|--:|
| YOLO-World v2 S / M / L | 0,397 / 0,462 / 0,459 | 0,263 / 0,315 / 0,316 | 26 / 57 / 94 | 7,5 / 13,7 / 22,8 | 6,8 / 12,3 / 20,3 | 21 / 26 / 32 |
| YOLOE-11 S / M / L | 0,434 / 0,509 / 0,527 | 0,286 / 0,344 / 0,361 | 20 / 41 / 52 | 7,1 / 14,0 / 16,1 | 4,9 / 13,4 / 15,8 | 24 / 28 / 32 |
| YOLOE-26 S / M / L | 0,462 / 0,517 / **0,539** | 0,308 / 0,349 / **0,370** | 20 / 42 / 51 | 7,6 / 15,6 / 18,0 | 5,2 / 13,7 / 15,8 | 24 / 31 / 34 |

Observaciones:

1. **YOLOE supera a YOLO-World a igual tamaño** (+0,04 a +0,08 de mAP50) y el L de YOLO-World
   no mejora al M. YOLOE-26 L tiene el mejor AP50 en 13 de los 16 objetos (uno empatado).
2. **Todos los modelos caben en tiempo real en el Neural Engine** (≤ 23 ms). En GPU sola son 4–6
   veces más lentos: el Neural Engine es imprescindible.
3. **La ruta completa de la app (Vision + fotograma 1920×1440 de ARKit) cuesta 18–34 ms**: la
   preparación de la imagen pesa tanto como el detector, sobre todo en los S. Optimizarla
   (reescalado propio, resolución de captura menor) es trabajo de D02.
4. **Variabilidad en el iPhone:** de una pasada a otra los modelos S varían ±2–5 ms, sin relación
   clara con el estado térmico (una pasada en caliente, guardada en `resultados/caliente/`, no se
   promedia). El iPad M1 es estable (±0,1 ms). Las diferencias entre familias del mismo tamaño
   están dentro de ese ruido; las diferencias entre tamaños, no.
5. Objetos difíciles para todos: **llaves** (AP50 ≤ 0,11, 43 positivas), **libro** (≤ 0,23,
   muchos libros pequeños en estanterías) y **gafas de sol** (≤ 0,38). Anomalía de YOLO-World L:
   cojín 0,059 y auriculares 0,143, por debajo de su propio S.

**Decisión (2026-11-11): YOLOE-26 L.** Es el más preciso
(mAP50 0,539, R@100 0,821), cuesta 18 ms en el iPhone (≈ 30 fps con la ruta de la app) y pesa
51 MB, menos que YOLO-World M. Alternativa ligera si hiciera falta liberar el Neural Engine para
la ruta lenta (VLM, D14): **YOLOE-26 S** (0,462, igual que YOLO-World M, 5–8 ms, 20 MB).

Consecuencias de cambiar de YOLO-World a YOLOE-26:
- El codificador de texto pasa de CLIP ViT-B/32 a **MobileCLIP2-B**, con pesos bajo la *Apple ML
  Research Model License* (solo investigación no comercial; válido para el TFG, pesos fuera del
  repo). Los vectores del diccionario se recalculan con MobileCLIP2 + RepRTA (D03).
- El codificador de respaldo dentro de la app (opción A) tendría que ser MobileCLIP2-B en Core ML:
  hay que comprobar su exportación y tamaño en D02.

Limitaciones: precisión medida en PyTorch FP32 (Core ML FP16 difiere < 0,015 en la prueba de
exportación); negativas submuestreadas a 600 por objeto; fotos de Flickr, no de personas ciegas
(ORBIT se evalúa en V02); posible solapamiento entre el preentrenamiento de ambos detectores
(GoldG incluye imágenes de COCO a través de GQA/Flickr30k) y las imágenes de evaluación.
