# V04 · Análisis estadístico y gráficas de la evaluación

Trabajo de Fin de Estudios del Grado en Ingeniería Informática de UNIR.

Reúne lo medido en las cuatro evaluaciones y escribe las tablas y figuras del capítulo de resultados.

| Origen | Entrada | Qué calcula |
|---|---|---|
| V02, detección | `evaluacion/v02/resultados/deteccion.json` | Distribución de la exhaustividad por objeto en COCO/LVIS; vídeos de ORBIT localizados con su intervalo de Wilson; brecha entre los dos conjuntos en los objetos comunes y correlación de Spearman |
| V01, rendimiento | `evaluacion/v01/datos/*.json` | Por pasada de resistencia: fotogramas por segundo, minutos por debajo de 15, minutos hasta el estado térmico *serious*, peor p95, batería por hora y memoria |
| V03, distancia y obstáculos | `evaluacion/v03/datos/*.csv` | Comprueba si hay medidas; las tablas son de `evaluacion/v03/analizar_v03.py` |
| V05, escenarios | `--metricas` (exportaciones de la app) o `--intentos` (hoja a mano) | Por escenario: tasa de éxito con intervalo de Wilson, mediana del tiempo hasta encontrar con intervalo por bootstrap, rechazos por intento; Fisher exacto y permutación de medianas entre los escenarios 1 y 2 y entre 3 y 4; actuación del filtro de tamaño |

Lo que no tiene datos aparece en el informe como «Sin medidas» o «Sin datos».

## Cómo se ejecuta

```bash
python3 evaluacion/v04/analizar_v04.py --metricas evaluacion/v05/datos/metricas_*.json
```

Con la hoja apuntada a mano (una fila por intento, plantilla en `plantillas/intentos.csv`; es la única
fuente que dice si el intento fue con los ojos vendados y cuántos «no es esto» hicieron falta):

```bash
python3 evaluacion/v04/analizar_v04.py --intentos evaluacion/v05/datos/intentos.csv
```

Las búsquedas anteriores al 2026-11-24 se descartan (`--desde`): contaban el tiempo en segundo plano.
Solo necesita la biblioteca estándar; con matplotlib instalado escribe además las figuras.

## Método

Las muestras son pequeñas, así que no se supone normalidad (`estadistica.py`): intervalo de Wilson
para proporciones, bootstrap percentil con 10 000 remuestreos para medianas, prueba exacta de Fisher
para comparar tasas de éxito y prueba de permutaciones para comparar medianas. La semilla es fija y
el resultado se repite.

Límites que el informe recuerda: los vídeos de ORBIT se tratan como independientes aunque hay varios
por persona; las pasadas de resistencia son únicas y no admiten contraste; los escenarios los hace un
solo participante que conoce la casa y la aplicación.

## Pruebas

```bash
python3 -m unittest discover -s evaluacion/v04 -p 'test_*.py'
```
