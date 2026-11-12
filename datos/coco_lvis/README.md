# COCO 2017 + LVIS v1 — conjunto de calibración y evaluación (tarea T01)

Proyecto desarrollado como parte del **Trabajo de Fin de Estudios del Grado en Ingeniería
Informática de UNIR**.

## Qué es y para qué se usa

Subconjunto de imágenes de COCO 2017 con los objetos del diccionario de la app, etiquetado
**sin anotación manual** a partir de las anotaciones públicas de COCO (Lin et al., 2014) y LVIS
(Gupta et al., 2019). LVIS reanota las mismas imágenes de COCO con 1203 categorías, entre ellas las
que COCO no tiene (gafas, llaves, cartera, zapato, auriculares, cojín).

Tiene dos particiones **sin imágenes en común**:

| Partición | Imágenes | Origen | Uso |
|---|--:|---|---|
| `calibracion` | 9.069 | COCO train2017 que no está en LVIS val | Calibrar el umbral por objeto (D04) |
| `evaluacion` | 6.075 | LVIS val (incluye casi todo COCO val2017) | Elegir modelo (T03) y evaluar (V02) |

El detector no se entrena con ninguna: es de vocabulario abierto y se usa preentrenado. La
separación garantiza que los umbrales no se ajustan sobre las mismas imágenes con las que se mide
el resultado. ORBIT ([`../orbit/`](../orbit/README.md)) se usa solo para evaluar.

## Licencias

| Elemento | Licencia | Fuente |
|---|---|---|
| Anotaciones COCO 2017 | CC BY 4.0 (COCO Consortium) | [cocodataset.org](https://cocodataset.org/#termsofuse) |
| Anotaciones LVIS v1 | CC BY 4.0 | [lvisdataset.org](https://www.lvisdataset.org/dataset) |
| Imágenes | Las de Flickr, una por imagen (campo `licencia` del manifiesto; ver `licencias_imagenes` en las anotaciones) | images.cocodataset.org |

Licencias de las 15.144 imágenes seleccionadas (ids de COCO): 1 BY-NC-SA 4.362 · 2 BY-NC 2.120 ·
3 BY-NC-ND 3.998 · 4 **BY** 2.467 · 5 **BY-SA** 1.436 · 6 BY-ND 725 · 7 sin copyright conocido 36.
Para figuras de la memoria, preferir las de licencia 4, 5 o 7.

**Las imágenes no se suben al repositorio.** En la memoria solo se mostrarán imágenes con licencia
CC BY (no NC/ND si se modifican), citando autor y licencia. El script comprueba el SHA-256 de los
tres ZIP de anotaciones en cada ejecución.

Citas:
- Lin, T.-Y., Maire, M., Belongie, S., Hays, J., Perona, P., Ramanan, D., Dollár, P. y Zitnick, C. L.
  (2014). Microsoft COCO: Common objects in context. En *Computer Vision – ECCV 2014* (pp. 740–755).
  Springer. https://doi.org/10.1007/978-3-319-10602-1_48
- Gupta, A., Dollár, P. y Girshick, R. (2019). LVIS: A dataset for large vocabulary instance
  segmentation. En *2019 IEEE/CVF CVPR* (pp. 5351–5359). IEEE. https://doi.org/10.1109/CVPR.2019.00550

## Uso

```bash
python3 datos/coco_lvis/preparar_coco_lvis.py --simular   # selecciona y escribe manifiesto y anotaciones
python3 datos/coco_lvis/preparar_coco_lvis.py             # además descarga las imágenes (reanudable)
```

Solo biblioteca estándar de Python (≥ 3.9). La selección es determinista (`--semilla 2026`); los
topes por objeto se cambian con `--max-positivos` y `--max-negativos` (300 por defecto). El JSON
de LVIS train (1,1 GB) se lee en flujo descartando las máscaras, para no necesitar ~8 GB de RAM.

```
datos/coco_lvis/
├── preparar_coco_lvis.py, README.md, manifiesto_coco_lvis.csv   ← en Git
├── fuentes/        ← ignorado: ZIP de anotaciones de COCO y LVIS (650 MB)
├── imagenes/<train2017|val2017>/<id>.jpg                         ← ignorado
└── anotaciones/<calibracion|evaluacion>.json                     ← ignorado (se regenera)
```

`anotaciones/<particion>.json` contiene, por imagen, `estados` y `cajas` por objeto: cajas
`[x, y, ancho, alto, ignorar]` en píxeles con origen arriba a la izquierda; `ignorar = 1` en las
cajas `iscrowd` de COCO (grupos de objetos), que no cuentan como acierto ni como fallo.
El manifiesto guarda los mismos estados, sin las cajas.

## Reglas de etiquetado

Estado de cada objeto en cada imagen:

| Código | Significado | Uso en calibración/evaluación |
|---|---|---|
| `P` | Positivo: hay cajas y están todas las instancias | Exhaustividad y falsos positivos |
| `p` | Positivo no exhaustivo (LVIS `not_exhaustive_category_ids`) | Solo exhaustividad sobre las cajas anotadas |
| `N` | Negativo verificado: el objeto no está | Falsos positivos |
| vacío | Desconocido | No se usa para ese objeto |

- **Objetos con categoría en COCO** (mando, móvil, libro, taza, botella, mochila, portátil, ratón,
  silla): decide COCO, anotado de forma exhaustiva en todas sus imágenes. No se mezclan cajas de
  LVIS para no contar dos veces la misma instancia.
- **Objetos solo en LVIS:** LVIS es *federado*: cada categoría está verificada solo en una parte de
  las imágenes. Positivo si hay cajas de alguna de sus categorías; negativo solo si la categoría
  principal está en `neg_category_ids` de la imagen y no aparece ninguna categoría *relacionada*.
- **Categorías relacionadas** (ambiguas; ni positivas ni negativas): gafas ↔ gafas de sol y
  prismáticos; llaves ↔ tarjeta llave; cartera ↔ bolso; móvil ↔ teléfono fijo; libro ↔ cuaderno y
  folleto; taza ↔ vaso y vaso de papel; mochila ↔ bolso; zapato ↔ bota de esquí y chanclo;
  silla ↔ silla de ruedas; cojín ↔ almohada. La correspondencia exacta está en `DICCIONARIO`.

Selección: por objeto y partición se toman hasta 300 positivas (primero las exhaustivas) y 300
negativas. En los objetos de COCO la mitad de las negativas son **difíciles** (imágenes que
contienen otro objeto del diccionario, p. ej. un portátil para la consulta «ratón», el falso
positivo visto en la prueba de concepto). Como cada imagen se etiqueta para todos los objetos, los
recuentos finales superan esos topes: una imagen elegida por «silla» cuenta también como
negativa verificada de «ratón» si no hay ratón.

## Recuento (2026-11-11)

Descarga del 2026-11-11: **15.144 imágenes (2,3 GB), 0 errores**; revisión visual de una muestra de cajas por objeto correcta.

| Objeto | Fuente | Calibración P / p / N | Evaluación P / p / N |
|---|---|--:|--:|
| gafas | LVIS | 713 / 13 / 531 | 324 / 6 / 154 |
| gafas negras | LVIS | 713 / 13 / 531 | 324 / 6 / 154 |
| gafas de sol | LVIS | 457 / 12 / 351 | 320 / 12 / 177 |
| llaves | LVIS | 161 / 34 / 345 | 40 / 3 / 183 |
| mando a distancia | COCO | 759 / 0 / 8.310 | 423 / 0 / 5.652 |
| móvil | COCO | 1.006 / 0 / 8.063 | 554 / 0 / 5.521 |
| cartera | LVIS | 111 / 2 / 360 | 24 / 0 / 186 |
| libro | COCO | 1.127 / 0 / 7.942 | 643 / 0 / 5.432 |
| taza | COCO | 1.356 / 0 / 7.713 | 879 / 0 / 5.196 |
| botella | COCO | 1.220 / 0 / 7.849 | 813 / 0 / 5.262 |
| mochila | COCO | 778 / 0 / 8.291 | 517 / 0 / 5.558 |
| zapato | LVIS | 625 / 69 / 331 | 454 / 41 / 151 |
| auriculares | LVIS | 342 / 9 / 346 | 104 / 5 / 200 |
| portátil | COCO | 929 / 0 / 8.140 | 542 / 0 / 5.533 |
| ratón | COCO | 632 / 0 / 8.437 | 326 / 0 / 5.749 |
| silla | COCO | 1.913 / 0 / 7.156 | 1.261 / 0 / 4.814 |
| cojín | LVIS | 420 / 27 / 338 | 181 / 31 / 146 |
| **Imágenes** | | **9.069** | **6.075** |

## Ampliación a los 145 objetos del diccionario (D04, 2026-11-11)

`--diccionario completo` aplica las mismas reglas a todos los objetos de
[`modelos/diccionario/objetos.csv`](../../modelos/diccionario/objetos.csv) que tienen categoría en
COCO o LVIS (140 de 145; la clave es el `id` del objeto). La selección de 17 objetos de T01 se
conserva sin cambios (`anotaciones/<particion>.json`, `manifiesto_coco_lvis.csv`) porque es la que
usaron T03, D02 y D03.

```bash
python3 datos/coco_lvis/preparar_coco_lvis.py --diccionario completo --simular
python3 datos/coco_lvis/preparar_coco_lvis.py --diccionario completo --hilos 32
```

| Partición | Imágenes | Uso |
|---|--:|---|
| `anotaciones/completo/calibracion.json` | 50.947 | Umbral por objeto (D04, `modelos/calibrar_umbrales.py`) |
| `anotaciones/completo/evaluacion.json` | 17.709 | Evaluación de la detección (V02) |

En total son 68.656 imágenes (~9 GB) y las 15.144 de T01 están incluidas. El manifiesto
`manifiesto_coco_lvis_completo.csv` solo lista las imágenes (id, partición, licencia, tamaño): con
145 columnas de estados pesaría decenas de MB. Los estados y las cajas se regeneran de forma
determinista con el script (semilla 2026). Objetos con pocas positivas en calibración (< 20):
pasaporte 12, perfume 13 y maquinilla 10. Esos y los 5 sin categoría (lupa, tableta, cargador,
cable, mechero) se quedan con el umbral por defecto.

## Limitaciones a declarar en la memoria

- **Sin color:** «gafas negras» usa las mismas etiquetas que «gafas»; COCO/LVIS no anotan
  atributos. Candidatos revisados para RF-15 (2026-11-11): **PACO** (Ramanathan et al., 2023;
  colores dominantes sobre imágenes de LVIS, código MIT) no incluye gafas ni declara licencia
  para sus anotaciones; **VAW** (Pham et al., 2021; colores sobre Visual Genome) sí podría tener
  gafas, pero su licencia de Adobe es solo para investigación no comercial (válida para el TFG,
  pesos y datos fuera del repo). Decisión pendiente en V02.
- **Pocas muestras en evaluación** de llaves (40 positivas) y cartera (24): resultados indicativos.
- **Fotos de Flickr, no de personas ciegas:** objetos bien encuadrados y en contextos variados
  (muchos exteriores). Por eso V02 se complementa con ORBIT.
- **Negativos de LVIS por verificación humana parcial:** un negativo verificado lo es para la
  categoría principal; los objetos relacionados se excluyen, pero puede haber errores de anotación.
- **Posible solapamiento con el preentrenamiento:** algunos detectores de vocabulario abierto usan
  conjuntos con imágenes de COCO (p. ej. GoldG/Flickr30k); revisarlo para el modelo elegido en T03.
