# V02 · Evaluación de la detección

Trabajo de Fin de Estudios del Grado en Ingeniería Informática de UNIR.

Mide el detector tal como lo lleva la app (YOLOE-26 L a 8 bits en Core ML, vectores y umbrales de
`consultas.json`) con datos que no intervinieron en la calibración de los umbrales.

| Conjunto | Qué aporta | Qué se mide |
|---|---|---|
| COCO/LVIS, partición de evaluación | Imágenes con el objeto (P, p) y negativas verificadas (N) de los objetos del diccionario | Exhaustividad, alarmas falsas y errores de posición por objeto con el umbral calibrado, con el de localización (1,5 ×) y con un umbral común de 0,25; si el criterio de calibración (≤ 2 % de alarmas) se mantiene fuera de la partición con la que se fijó |
| ORBIT (Massiceti et al., 2021) | Vídeos grabados por personas ciegas o con baja visión, con una caja por fotograma | Tasas por fotograma y, reproduciendo el filtro temporal de la app (localizar: 1,5 × umbral en 5 de 8 fotogramas; seguir: umbral en 3 de 5), en cuántos vídeos se localiza el objeto, cuánto tarda y cuántas veces se localiza otra cosa |

## Cómo se ejecuta

Hacen falta los datos de `datos/coco_lvis` (con `--diccionario completo`) y `datos/orbit`, y el
modelo generado por `modelos/exportar_detector.py`.

```bash
poc/.venv/bin/python evaluacion/v02/evaluar_deteccion.py
```

La inferencia se guarda en `evaluacion/v02/cache/` (sin versionar) y se reanuda si se interrumpe.
Para rehacer solo las tablas:

```bash
poc/.venv/bin/python evaluacion/v02/evaluar_deteccion.py --solo-analisis
```

Los resultados quedan en `resultados/deteccion.json` (todos los números) y `resultados/resultados.md`
(tablas para la memoria).

## Qué no cubre

- **Filtro de tamaño con LiDAR (RF-16):** ninguno de los dos conjuntos tiene profundidad. Se evalúa
  con los registros de la app en las pruebas de escenarios (V05).
- **Descripción por atributos (RF-15):** COCO, LVIS y ORBIT no anotan color ni material. La única
  evidencia son las pruebas en el dispositivo del 2026-11-19 (ratón frente a funda blanca).
- **Comprobación con el modelo de visión y lenguaje:** se midió aparte en `modelos/vlm/`.
- En ORBIT solo está anotado el objeto del vídeo: una localización fuera de su caja cuenta como
  error aunque en la imagen hubiera otro objeto de la misma clase.
- Como la app, de cada imagen se toma solo la detección de mayor puntuación.
