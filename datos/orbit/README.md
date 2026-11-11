# ORBIT — conjunto de validación realista (tarea T02)

Proyecto desarrollado como parte del **Trabajo de Fin de Estudios del Grado en Ingeniería
Informática de UNIR**.

## Qué es y para qué se usa

[ORBIT](https://city.figshare.com/articles/dataset/_/14294597) (Massiceti et al., 2021) contiene
vídeos de objetos personales grabados con el móvil por **personas ciegas o con baja visión** en su
propia casa. Es el caso de uso de este TFG, así que sirve como prueba realista del detector
(tarea V02): encuadres imperfectos, desenfoque, objetos parciales o fuera de plano.

Se usan solo los vídeos *clutter* (el objeto en su entorno, rodeado de otros objetos), porque son
los únicos que tienen una **caja por fotograma** con la posición del objeto (o la marca
`object_not_present_issue` si no está en el plano). Los vídeos *clean* (objeto aislado) no aportan
nada a la evaluación de la búsqueda.

El detector **no se entrena ni se ajusta** con ORBIT: se usa únicamente para evaluar. Por eso se
toman los vídeos de sus tres particiones (train, validation y test), que en ORBIT separan a las
personas para su protocolo de aprendizaje con pocos ejemplos, que aquí no se aplica. La calibración
de umbrales se hace con COCO/LVIS (T01), nunca con ORBIT, para que la evaluación sea independiente.

## Licencias

| Elemento | Licencia | Fuente |
|---|---|---|
| Vídeos (fotogramas JPG 1080×1080) | CC BY 4.0 | Figshare, DOI [10.25383/city.14294597.v3](https://doi.org/10.25383/city.14294597.v3) |
| Cajas por fotograma y grupos de objetos | MIT, © Microsoft Corporation | [microsoft/ORBIT-Dataset](https://github.com/microsoft/ORBIT-Dataset) (`data/`) |

El script comprueba en cada ejecución que la licencia de Figshare sigue siendo CC BY 4.0 y que los
MD5 de los ZIP no han cambiado. **Las imágenes no se suben al repositorio** (tamaño y respeto a los
participantes: aparecen sus casas y, a veces, sus manos). En la memoria solo se mostrarán fotogramas
sin personas ni datos identificables, citando la fuente.

Cita: Massiceti, D., Zintgraf, L., Bronskill, J., Theodorou, L., Harris, M. T., Cutrell, E.,
Morrison, C., Hofmann, K. y Stumpf, S. (2021). ORBIT: A real-world few-shot dataset for teachable
object recognition. En *2021 IEEE/CVF International Conference on Computer Vision (ICCV)*
(pp. 10798–10808). IEEE. https://doi.org/10.1109/ICCV48922.2021.01064

## Descarga selectiva

ORBIT completo son 97 GB (82 GB las tres particiones del *benchmark*). Figshare sirve los ZIP desde
Amazon S3, que admite peticiones HTTP por rangos, así que `preparar_orbit.py` lee el índice central
de cada ZIP remoto y descarga **solo los fotogramas de los vídeos que interesan** (4,4 GB de 82 GB). Cada
fotograma se valida con el CRC-32 del ZIP.

```bash
python3 datos/orbit/preparar_orbit.py --simular   # cuenta vídeos y MB, sin descargar imágenes
python3 datos/orbit/preparar_orbit.py             # descarga (se puede reanudar)
```

Solo usa la biblioteca estándar de Python (≥ 3.9). Los datos se guardan en esta misma carpeta,
**sin versionar** (`.gitignore`); solo se versionan el script, este README y el manifiesto:

```
datos/orbit/
├── preparar_orbit.py, README.md, manifiesto_orbit.csv           ← en Git
├── fotogramas/<particion>/<persona>/<objeto>/clutter/<video>/<video>-00001.jpg   ← ignorado
├── anotaciones/<particion>/<video>.json   ← ignorado: {fotograma: {object_bounding_box: {x,y,w,h} | null,
│                                          #                       object_not_present_issue: bool}}
└── fuentes/                               ← ignorado: orbit_extra_annotations.zip, grupos de objetos
```

Las cajas están en píxeles del fotograma original (1080×1080), con origen en la esquina superior
izquierda.

## Correspondencia con el diccionario de la app

Cada participante etiquetó sus objetos con texto libre ("my keys", "front door keys"…). ORBIT agrupa
esas etiquetas en grupos (`object_clusters_benchmark.txt`); el script asigna cada grupo a una entrada
del diccionario de la app (`DICCIONARIO_A_GRUPOS`). El resultado por vídeo está en
[`manifiesto_orbit.csv`](manifiesto_orbit.csv).

| Entrada del diccionario | Vídeos | Fotogramas con el objeto | Fotogramas sin el objeto | Personas |
|---|--:|--:|--:|--:|
| llaves | 60 | 19.591 | 1.928 | 31 |
| cartera | 53 | 19.393 | 949 | 21 |
| auriculares | 65 | 26.163 | 901 | 28 |
| mando a distancia | 55 | 20.356 | 516 | 27 |
| portátil | 2 | 1.179 | 20 | 1 |
| móvil | 27 | 8.578 | 435 | 13 |
| ratón | 3 | 1.198 | 11 | 2 |
| zapato | 12 | 4.672 | 346 | 7 |
| gafas de sol | 25 | 14.776 | 116 | 12 |
| gafas | 12 | 5.861 | 381 | 7 |
| mochila | 23 | 6.422 | 180 | 9 |
| cojín | 1 | 569 | 0 | 1 |
| taza | 20 | 8.417 | 367 | 13 |
| botella | 7 | 2.053 | 479 | 5 |
| **Total** | **365** | **139.228** | **6.629** | **59** |

Resultado de la descarga del 2026-11-11: **365 vídeos, 145.857 fotogramas (4,4 GB)** de 59 personas (validation 20, test 157, train 188 vídeos), comprobados uno a uno contra su anotación. SHA-256 de `orbit_extra_annotations.zip`: `d41069ced49064cf795c32d55faacad726549d557f7ba0997742daf7c29411fc`.

## Limitaciones a declarar en la memoria

- **Una sola caja por fotograma:** solo está anotado el objeto de ese vídeo. Si en un vídeo de llaves
  aparece también un móvil, no hay caja del móvil; por tanto, para cada vídeo solo se evalúa la
  consulta de su objeto (precisión y exhaustividad de esa consulta).
- **Muestra desigual:** llaves, cartera, auriculares y mando tienen más de 50 vídeos cada uno;
  portátil, ratón y cojín tienen 1–3. Los resultados por objeto con pocos vídeos se presentarán como
  indicativos, no concluyentes. Libro y silla no aparecen en ORBIT.
- **«Auriculares»** mezcla auriculares de diadema (grupo 6) con intraurales tipo AirPods (grupos 5 y
  7) — 20 vídeos de diadema y 45 intraurales —: el manifiesto guarda el grupo para poder separarlos en V02.
- **Pocos negativos:** solo el 4,5 % de los fotogramas (6.629) no contiene el objeto, así que los
  falsos positivos se medirán sobre todo lanzando consultas de *otros* objetos (p. ej. «llaves» en un
  vídeo de taza). Ahí la ausencia no está garantizada (no está anotada), lo que hay que revisar a
  mano en una muestra o declarar como limitación en V02.
- Sin profundidad: ORBIT no tiene datos de LiDAR, así que el filtro de tamaño físico (RF-16) no se
  puede evaluar con él; se evalúa con las fotos propias de V02.
