# Modelos de la app (tarea D02)

Proyecto desarrollado como parte del **Trabajo de Fin de Estudios del Grado en Ingeniería
Informática de UNIR**.

Scripts que generan los modelos Core ML de la app. Los pesos y los `.mlpackage` **no se versionan**
(`modelos/coreml/` y `app/BuscaObjetos/Generado/` están en `.gitignore`); sus licencias, en
`THIRD_PARTY_LICENSES.md` (YOLOE: AGPL-3.0; MobileCLIP2: apple-amlr, solo investigación).

| Script | Qué hace |
|---|---|
| `exportar_detector.py` | YOLOE-26 L → Core ML (iOS 18) en FP16 y cuatro variantes con los pesos comprimidos |
| `evaluar_coreml.py` | mAP50 de cada variante **ejecutando Core ML** en la partición de evaluación de COCO/LVIS (protocolo de T03) |
| `preparar_app.py` | Copia la variante elegida a la app como `DetectorYOLOE26L.mlpackage` |
| `diccionario/` | Diccionario de 145 objetos y generador de `consultas.json` (D03, ver su [README](diccionario/README.md)) |

```bash
poc/.venv/bin/python modelos/exportar_detector.py      # ~2 min (necesita scikit-learn para la paletización)
poc/.venv/bin/python modelos/evaluar_coreml.py         # ~3 min por variante en un Mac M5
poc/.venv/bin/python modelos/preparar_app.py --variante pal8
poc/.venv/bin/python modelos/diccionario/generar_diccionario.py
cd app && xcodegen generate                            # y compilar en Xcode
```

La latencia en el iPhone se mide con la app de `benchmark/ios` (misma metodología que T03):
`-autorun YES -modelos yoloe-26l-fp16,yoloe-26l-pal8,yoloe-26l-lin8,yoloe-26l-pal6,yoloe-26l-pal4`,
una pasada en orden directo y otra con `-inverso YES`.

## Resultados (2026-11-11)

Precisión: Core ML en el Mac M5, partición de evaluación (16 objetos, una consulta por pasada).
Latencia: iPhone 14 Pro Max (iOS 27.0.1), mediana de 100 inferencias del modelo solo, media de las
dos pasadas. JSON en `resultados/`.

| Variante | Compresión de pesos | Tamaño (MB) | mAP50 | mAP50:95 | iPhone, `.all` (ms) | iPhone, CPU + ANE (ms) |
|---|---|--:|--:|--:|--:|--:|
| fp16 | ninguna (referencia de T03) | 50,7 | 0,539 | 0,370 | 17,2 | 17,0 |
| **pal8** | **paletización k-means 8 bits por tensor** | **25,7** | **0,538** | **0,369** | **13,1** | **15,7** |
| lin8 | int8 lineal simétrica por canal | 25,6 | 0,394 | 0,205 | 12,9 | 14,0 |
| pal6 | paletización 6 bits por tensor | 19,3 | 0,440 | 0,283 | 12,2 | 13,9 |
| pal4 | paletización 4 bits, grupos de 16 canales | 13,1 | 0,317 | 0,185 | 16,2 | 14,7 |

Observaciones:
- **Core ML reproduce la precisión de PyTorch** (0,539 en T03): el letterbox, la decodificación y la
  forma de pasar el vector de texto son equivalentes a los de Ultralytics.
- **Variante elegida: pal8.** Pierde 0,001 de mAP50 (dentro del ruido; por
  objeto, como mucho 0,004), ocupa la mitad y es ~4 ms más rápida en el iPhone: el Neural Engine
  del A16 trabaja en FP16 igualmente, pero lee de memoria la mitad de pesos.
- La cuantización lineal int8 cae a 0,394 aunque su error en una sola imagen era pequeño: una
  prueba con una imagen no basta para validar una compresión. La paletización de 8 bits representa
  mejor las distribuciones de pesos con colas; a 6 y 4 bits ya se pierde demasiado.
- La variabilidad entre pasadas del iPhone (±2–4 ms, ya vista en T03) es del orden de la diferencia
  entre variantes rápidas; la de pal8 frente a FP16 se repite en las dos pasadas.
- No se prueba W8A8 (cuantización de activaciones): necesita calibración y el A16 no la acelera.
