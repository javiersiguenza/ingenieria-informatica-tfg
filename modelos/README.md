# Modelos de la app (tareas D02, D03 y D05)

Proyecto desarrollado como parte del **Trabajo de Fin de Estudios del Grado en Ingeniería
Informática de UNIR**.

Scripts que generan los modelos Core ML de la app. Los pesos y los `.mlpackage` **no se versionan**
(`modelos/coreml/` y `app/BuscaObjetos/Generado/` están en `.gitignore`); sus licencias, en
`THIRD_PARTY_LICENSES.md` (YOLOE: AGPL-3.0; MobileCLIP2: apple-amlr, solo investigación).

| Script | Qué hace |
|---|---|
| `exportar_detector.py` | YOLOE-26 L → Core ML (iOS 18) en FP16 y cuatro variantes con los pesos comprimidos |
| `evaluar_coreml.py` | mAP50 de cada variante **ejecutando Core ML** en la partición de evaluación de COCO/LVIS (protocolo de T03) |
| `exportar_codificador.py` | Codificador de texto MobileCLIP2-B + RepRTA → Core ML (FP16 y 3 variantes comprimidas) y coseno frente a PyTorch (D05) |
| `evaluar_codificador.py` | mAP50 del detector con los vectores del codificador Core ML frente a los de PyTorch (D05) |
| `generar_tokenizador.py` | Tabla BPE de CLIP para el tokenizador Swift y 222 casos de prueba con los tokens de referencia (D05) |
| `preparar_app.py` | Copia las variantes elegidas a la app (`DetectorYOLOE26L.mlpackage`, `CodificadorMobileCLIP2B.mlpackage`) |
| `calibrar_umbrales.py` | Umbral de confianza de cada objeto con la partición de calibración de COCO/LVIS (D04) → `diccionario/umbrales.csv` |
| `diccionario/` | Diccionario de 145 objetos y generador de `consultas.json` (D03, ver su [README](diccionario/README.md)) |

```bash
poc/.venv/bin/python modelos/exportar_detector.py      # ~2 min (necesita scikit-learn para la paletización)
poc/.venv/bin/python modelos/evaluar_coreml.py         # ~3 min por variante en un Mac M5
poc/.venv/bin/python modelos/exportar_codificador.py   # ~2 min; desde la raíz (necesita mobileclip2_b.ts)
poc/.venv/bin/python modelos/evaluar_codificador.py    # ~8 min
poc/.venv/bin/python modelos/generar_tokenizador.py    # recursos del tokenizador Swift
poc/.venv/bin/python modelos/preparar_app.py --variante pal8 --codificador pal8
poc/.venv/bin/python modelos/calibrar_umbrales.py         # ~20 min la 1.ª vez (caché por objeto)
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

## Codificador de texto (D05, 2026-11-11)

Respaldo del diccionario (AD-04): si el objeto pedido no está en `consultas.json`, la app tokeniza el
texto en inglés en Swift (`TokenizadorCLIP`) y el codificador devuelve el mismo vector que
`get_text_pe` de Ultralytics: `tokens (1, 77) int32 → MobileCLIP2-B → RepRTA → L2 → vector (1, 512)`.
Resultados en `resultados/codificador.json` y `resultados/codificador_deteccion.json`.

Coseno frente a PyTorch FP32 en 195 frases: las 159 formulaciones del diccionario, 20 objetos fuera de
él y 16 descripciones con atributos («black glasses», «car keys with a red keychain»). Criterio de
RF-02: ≥ 0,98.

| Variante | Tamaño (MB) | Coseno mínimo (Mac, CPU) | Coseno mínimo (Mac, todas las unidades) | mAP50 del detector |
|---|--:|--:|--:|--:|
| PyTorch (referencia) | 254 (TorchScript FP32) | 1 | 1 | 0,545 |
| fp16 | 130,2 | 0,9999 | 1,0000 | — |
| **pal8** | **65,3** | **0,9996** | **0,9996** | **0,545** |
| lin8 | 65,5 | 0,9992 | 0,9992 | 0,546 |
| pal6 | 49,0 | 0,9413 | 0,9416 | — |

mAP50: detector de la app (pal8) en los 16 objetos de la partición de evaluación, con el vector de cada
objeto calculado por PyTorch o por el codificador Core ML; diferencia máxima por objeto 0,002 (pal8).

**En el iPhone 14 Pro Max** (autocomprobación de la app con 5 objetos del diccionario):

| Unidad de cómputo | Coseno con el diccionario | Carga | Por consulta |
|---|--:|--:|--:|
| CPU | 0,9998 | — | — |
| CPU + GPU (**elegida**) | 0,9999 | 1,2 s | 19,9 ms (1.ª: 530 ms) |
| CPU + Neural Engine | **0,12–0,15** | 19–35 s (compilación) | 9–11 ms |

Observaciones:
- **Variante elegida: pal8**: cumple el criterio con margen, la mitad que
  FP16 y coincide con la estimación de arquitectura.md §5 (≈ 64 MB). lin8 es equivalente; pal6 ya no
  cumple. La app pasa a ocupar 89 MB (límite de RNF-15: 200 MB).
- **El Neural Engine del A16 calcula mal este modelo** y el Mac M5 no: la comprobación en el Mac no
  bastaba. Se ejecuta en CPU + GPU, que como solo corre una vez por consulta no afecta a la búsqueda
  (20 ms frente al ~1 s del reconocimiento de voz). La causa exacta no se ha aislado; una sospecha, el
  `argmax` sobre los ids de los tokens (en FP16 49406 y 49407 son iguales), se corrigió en el grafo
  (`corregir_argmax`) sin que cambiara el resultado en el Neural Engine.
- La máscara causal de la atención (constante con −∞) se excluye de la compresión.

## Calibración de umbrales por objeto (D04, 2026-11-12)

`calibrar_umbrales.py` pasa el detector Core ML pal8, con el vector de `consultas.json` (el de la
app), por la partición de **calibración** de `datos/coco_lvis` (`--diccionario completo`, sin
imágenes en común con la de evaluación de V02). Por objeto toma hasta 400 imágenes positivas y 600
negativas: 133.000 inferencias en ~19 min en el Mac M5. Igual que la app, en cada imagen se queda
con la detección de mayor puntuación que supera el umbral.

**Criterio** (decidido el 2026-11-12): el umbral de cada
objeto es el **menor con el que, como mucho, el 2 % de las imágenes sin el objeto dan una alarma
falsa**, y nunca baja de 0,10. Se mide por fotograma y antes del filtro de tamaño con LiDAR y de la
confirmación k de n, que reducen más las alarmas. El **umbral por defecto** es el percentil 75 de
los calibrados, **0,245**, es decir, el que cumple el criterio en 3 de cada 4 objetos conocidos. Lo
reciben los objetos con pocos datos (pasaporte, maquinilla y perfume, con < 20 positivas), los 5 sin
categoría en COCO/LVIS y los objetos que la app no tiene en el diccionario.

| Configuración (137 objetos calibrados, medias) | Exhaustividad | Alarmas falsas | Errores de posición | Precisión | Objetos con alarmas > 2 % |
|---|--:|--:|--:|--:|--:|
| **Umbral por objeto (D04)** | **0,531** | **0,016** | 0,104 | 0,749 | **0** |
| Umbral global único (0,185: alarmas medias ≤ 2 %) | 0,507 | 0,020 | 0,096 | 0,758 | 47 |
| Umbral común provisional de D03 (0,25) | 0,466 | 0,014 | 0,080 | 0,777 | 32 |
| Umbral por defecto (0,245) aplicado a todos | 0,469 | 0,014 | 0,081 | 0,776 | 33 |

Exhaustividad = imágenes con el objeto en las que la mejor detección sobre el umbral cae en una caja
anotada (IoU ≥ 0,5). Error de posición = imágenes con el objeto en las que la mejor detección cae en
otro sitio. La precisión depende de la proporción de positivas y negativas de la muestra (~60/40) y
solo sirve para comparar configuraciones.

Distribución de los umbrales: mínimo 0,10 (52 objetos en el suelo), mediana 0,145, p75 0,245,
máximo 0,655 (botella). Sensibilidad al criterio (suelo 0,10): con el 5 % de alarmas 104 de 137
objetos caían en el suelo y el suelo decidía más que los datos; con el 1 % la exhaustividad media
bajaba a 0,472, casi igual que el umbral común de 0,25.

Observaciones:
- **Los objetos que COCO anota de forma exhaustiva** (botella 0,655, taza 0,565, cuenco 0,52, silla
  0,465, libro 0,46) reciben los umbrales más altos. Tienen negativas difíciles (escenas de cocina u
  oficina) y confusiones reales: las alarmas de taza con más puntuación son un bote de lápices, una
  bobina de hilo y un objeto pequeño de un mueble. El coste es que una taza grande y clara puede
  quedarse por debajo (0,37 en la foto de la prueba de integración de Q01).
- **Llaves: exhaustividad 0,08 y 35 % de errores de posición.** El detector apenas las encuentra en
  fotos de COCO. Es el objeto más citado en los estudios de búsqueda: hay que contrastarlo con ORBIT
  en V02 y, si se confirma, declararlo como limitación o buscar formulaciones alternativas.
- Otros objetos con exhaustividad < 0,10: tabaco, lata, medicamentos, termómetro, pañuelos de papel
  y linterna.
- Los umbrales salen de fotos de Flickr y no de fotogramas del iPhone a corta distancia. En la PoC se
  vieron falsos positivos de 0,18 a 0,38 en vídeo real que aquí no aparecen. Se validan en V02 (ORBIT)
  y V05 (escenarios).

