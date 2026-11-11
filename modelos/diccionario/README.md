# Diccionario de objetos (tarea D03)

Proyecto desarrollado como parte del **Trabajo de Fin de Estudios del Grado en Ingeniería
Informática de UNIR**.

Diccionario español → inglés de **145 objetos domésticos** con el vector de consulta precalculado
para el detector de la app (YOLOE-26 L), el rango de tamaño físico para el filtro de plausibilidad
con LiDAR (RF-16) y la correspondencia con COCO/LVIS para calibrar el umbral de cada objeto (D04).
Cubre la vía rápida de la consulta (AD-04, AD-11): si el objeto pedido está aquí, la app no
necesita ni traductor ni codificador de texto.

| Fichero | En Git | Qué es |
|---|---|---|
| `objetos.csv` | sí | **Fuente única**: una fila por objeto (separador `;`, se abre en Numbers/Excel) |
| `diccionario.py` | sí | Lectura, plurales y validación (solo biblioteca estándar) |
| `test_diccionario.py` | sí | Pruebas del CSV sin modelos: `python3 -m unittest discover -s modelos/diccionario` |
| `generar_diccionario.py` | sí | Calcula los vectores y escribe `app/BuscaObjetos/Generado/consultas.json` |
| `comparar_formulaciones.py` | sí | Experimento: ¿promediar sinónimos en inglés mejora la detección? |
| `../resultados/diccionario.json` | sí | Informe del diccionario generado (sin vectores) |
| `../resultados/formulaciones.json` | sí | Resultados del experimento |
| `consultas.json` | **no** | Los vectores salen de MobileCLIP2-B (licencia apple-amlr, solo investigación) |

```bash
python3 -m unittest discover -s modelos/diccionario            # valida objetos.csv
poc/.venv/bin/python modelos/diccionario/generar_diccionario.py  # ~20 s; después compilar la app
```

## Columnas de `objetos.csv`

| Columna | Contenido |
|---|---|
| `id` | Identificador estable en ASCII (`gafas_sol`): lo usan la app, las métricas y D04 |
| `categoria` | Personal, Salud, Electrónica, Ropa y calzado, Cocina, Baño, Hogar (submenús de la app) |
| `es` | Nombres y sinónimos separados por `\|`; el primero es el que se muestra y se dice |
| `en` | Formulaciones en inglés separadas por `\|`; el vector es su media normalizada |
| `tam_min`, `tam_max` | Lado mayor plausible en metros, con margen amplio (el objeto puede verse en parte) |
| `coco` | Categoría de COCO si existe: decide presencia/ausencia (regla de T01) |
| `lvis` | Ids de LVIS v1 que cuentan como el objeto; el primero es la categoría principal |
| `lvis_rel` | Ids de LVIS ambiguos (almohada para cojín): ni positivos ni negativos al calibrar |
| `notas` | Decisiones de cada fila |

## Criterios de selección

- **Objetos que una persona busca en casa**: los que se extravían (gafas, llaves, cartera, móvil,
  mando, auriculares, medicamentos…) y los que se buscan para usarlos (taza, cargador, enchufe,
  bastón…). Quedan fuera los muebles grandes y fijos (mesa, sofá, nevera), que no se pierden y que
  ya cubre el aviso de obstáculos, salvo la silla, que sirve de destino.
- **Que se puedan calibrar sin etiquetar nada**: 140 de los 145 tienen categoría en LVIS (32 también
  en COCO). Los 5 restantes (lupa, tableta, cargador, cable, mechero) son útiles pero no existen en
  ninguno de los dos conjuntos: recibirán el umbral por defecto y se declararán como limitación.
- **Nombres como los diría el usuario**, con variantes de España y de América («móvil | celular»,
  «gafas | lentes | anteojos») y los plurales regulares generados automáticamente (176). Un nombre
  no puede estar en dos objetos: el generador y la app lo comprueban. Las ambigüedades se resuelven
  a favor del uso más probable y se anotan («reloj» = de pulsera; «teléfono» = fijo; «zapatillas» =
  deportivas).
- **Nombres en inglés tomados de LVIS** y de su lista de sinónimos, en la forma más común.

## Resultados (2026-11-11)

Diccionario generado (`../resultados/diccionario.json`): 145 objetos, 481 nombres en español,
JSON de 629 KB (vectores redondeados a 5 decimales: coseno mínimo con el original 0,9999999).

Vectores más parecidos entre objetos (coseno), candidatos a confundirse: cojín ~ almohada 0,919;
chaqueta ~ abrigo 0,889; sandalias ~ zapatillas de casa 0,877; papel higiénico ~ rollo de cocina
0,857; gafas ~ gafas de sol 0,846. La mediana del vecino más cercano es 0,691. No es un problema
para la búsqueda (la app solo busca un objeto cada vez), pero explica falsos positivos de objetos
parecidos y es el motivo de las clases relacionadas (`lvis_rel`) al calibrar.

Experimento de formulaciones: ver la sección siguiente.
