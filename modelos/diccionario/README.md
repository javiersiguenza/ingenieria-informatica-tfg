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
- **Nombres en inglés tomados de LVIS** y de su lista de sinónimos, en la forma más común. **Una sola
  formulación por objeto**, salvo cuando la palabra española abarca objetos que se ven distintos
  («taza» = *mug* y *cup*; «bastón» = *white cane* y *walking cane*): 13 objetos tienen varias. La
  regla sale del experimento de abajo.

## Resultados (2026-11-11)

Diccionario generado (`../resultados/diccionario.json`): 145 objetos, 481 nombres en español,
JSON de 629 KB (vectores redondeados a 5 decimales: coseno mínimo con el original 0,9999999).

Vectores más parecidos entre objetos (coseno), candidatos a confundirse: cojín ~ almohada 0,919;
chaqueta ~ abrigo 0,889; sandalias ~ zapatillas de casa 0,877; papel higiénico ~ rollo de cocina
0,857; cargador ~ cable 0,845; gafas ~ gafas de sol 0,831. La mediana del vecino más cercano es 0,691. No es un problema
para la búsqueda (la app solo busca un objeto cada vez), pero explica falsos positivos de objetos
parecidos y es el motivo de las clases relacionadas (`lvis_rel`) al calibrar.

### ¿Promediar sinónimos en inglés ayuda?

`comparar_formulaciones.py`, con el detector de la app (Core ML pal8) y el protocolo de T03 en los 16
objetos con estados en COCO/LVIS. Regla decidida en **calibración** y confirmada en evaluación.

| Configuración | mAP50 calibración | mAP50 evaluación |
|---|--:|--:|
| `poc`: formulaciones de la PoC (las de T03/D02) | 0,543 | 0,538 |
| `d03`: todas las formulaciones del primer borrador | 0,546 | 0,541 |
| `primera`: solo la primera | 0,543 | 0,539 |

Por objeto (AP50 en calibración, una formulación → dos):

| Objeto | Formulaciones | Una | Dos | Diferencia |
|---|---|--:|--:|--:|
| taza | mug · cup | 0,582 | 0,702 | **+0,120** |
| auriculares | headphones · earphones | 0,276 | 0,279 | +0,003 |
| gafas | glasses · eyeglasses | 0,766 | 0,764 | −0,002 |
| llaves | keys · a bunch of keys | 0,042 | 0,033 | −0,009 |
| mando | remote control · TV remote | 0,508 | 0,497 | −0,011 |
| móvil | mobile phone · smartphone | 0,634 | 0,624 | −0,010 |
| zapato | shoe · sneaker | 0,568 | 0,557 | −0,011 |
| botella | bottle · water bottle | 0,665 | 0,641 | −0,024 |

La media sube solo por la taza: *mug* y *cup* son objetos que se ven distintos (y COCO anota ambos
como `cup`). Un sinónimo del mismo objeto, o un subtipo («water bottle»), diluye el vector y baja el
AP50 entre 0,01 y 0,02 en 6 de los 8 casos (en evaluación, el mismo patrón). **Regla aplicada**: una
formulación por objeto, y varias solo si nombran objetos visualmente distintos que el usuario llama
igual. Con ella se redujeron 30 de las 43 entradas con varias formulaciones. Es un criterio, no una
optimización objeto a objeto: elegir la mejor formulación de cada uno con los datos de calibración
se deja para D04 si los umbrales lo justifican, y de los 145 objetos solo estos 16 se han medido.

## Umbrales por objeto (D04)

`umbrales.csv` lo genera `modelos/calibrar_umbrales.py` (criterio y resultados en el
[README de modelos](../README.md)). Tiene el umbral de cada objeto con su origen (`calibrado`,
`datos_insuficientes`, `sin_datos`), las métricas de calibración y la fila `_por_defecto` (0,245).
`generar_diccionario.py` copia los umbrales en `consultas.json`. El umbral por defecto también está
en `CodificadorConDiccionario.umbralPorDefecto` (Swift) para los objetos fuera del diccionario, y una
prueba comprueba que coinciden.
