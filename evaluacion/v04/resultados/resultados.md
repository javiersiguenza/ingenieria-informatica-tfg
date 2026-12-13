# Análisis de los resultados de la evaluación (V04)

Generado por `analizar_v04.py`; no editar a mano. Intervalos del 95 %: Wilson para proporciones y bootstrap (10 000 remuestreos) para medianas.

## Detección (V02)

COCO/LVIS, 114 objetos, umbral calibrado: exhaustividad media 0,56; cuartiles 0,41, 0,57 y 0,75; 10 objetos por debajo de 0,25 y 26 con 0,75 o más. 35 objetos superan el 2 % de alarmas falsas con el que se calibraron (11 con el umbral de localización).

ORBIT: objeto localizado en 162 de 365 vídeos, 44 % (IC 95 %: 39 % a 50 %). El intervalo trata los vídeos como independientes y hay varios por persona, así que es algo optimista.

| Objeto | Vídeos | Localizados | Proporción | IC 95 % | Primera localización errónea |
|---|--:|--:|--:|--:|--:|
| cojín | 1 | 1 | 100 % | 21 % a 100 % | 1 |
| portátil | 2 | 2 | 100 % | 34 % a 100 % | 0 |
| ratón | 3 | 3 | 100 % | 44 % a 100 % | 0 |
| mando | 55 | 42 | 76 % | 64 % a 86 % | 11 |
| taza | 20 | 12 | 60 % | 39 % a 78 % | 2 |
| llaves | 60 | 35 | 58 % | 46 % a 70 % | 8 |
| gafas de sol | 25 | 13 | 52 % | 33 % a 70 % | 0 |
| zapato | 12 | 6 | 50 % | 25 % a 75 % | 3 |
| gafas | 12 | 5 | 42 % | 19 % a 68 % | 1 |
| móvil | 27 | 9 | 33 % | 19 % a 52 % | 0 |
| cartera | 53 | 17 | 32 % | 21 % a 45 % | 1 |
| mochila | 23 | 7 | 30 % | 16 % a 51 % | 2 |
| auriculares | 65 | 10 | 15 % | 9 % a 26 % | 12 |
| botella | 7 | 0 | 0 % | 0 % a 35 % | 0 |

Brecha entre conjuntos, 14 objetos presentes en los dos: exhaustividad media 0,54 en COCO/LVIS y 0,27 en ORBIT; correlación de rangos de Spearman 0,51; 13 de 14 objetos empeoran en ORBIT.

| Objeto | Vídeos de ORBIT | COCO/LVIS | ORBIT | Diferencia |
|---|--:|--:|--:|--:|
| gafas | 12 | 0,75 | 0,07 | −0,68 |
| mochila | 23 | 0,53 | 0,12 | −0,41 |
| auriculares | 65 | 0,40 | 0,04 | −0,36 |
| cartera | 53 | 0,58 | 0,23 | −0,35 |
| ratón | 3 | 0,84 | 0,52 | −0,32 |
| móvil | 27 | 0,56 | 0,25 | −0,32 |
| cojín | 1 | 0,56 | 0,24 | −0,31 |
| zapato | 12 | 0,41 | 0,10 | −0,31 |
| botella | 7 | 0,58 | 0,34 | −0,24 |
| portátil | 2 | 0,90 | 0,67 | −0,23 |
| taza | 20 | 0,55 | 0,37 | −0,18 |
| gafas de sol | 25 | 0,24 | 0,15 | −0,09 |
| mando | 55 | 0,48 | 0,45 | −0,04 |
| llaves | 60 | 0,16 | 0,23 | 0,07 |

## Rendimiento en el iPhone (V01)

| Inicio (UTC) | Min | fot/s medio | fot/s mín.–máx. | Min < 15 fot/s | Térmico inicial | Peor térmico | Min hasta serious | Peor p95 total (ms) | Batería (puntos/h) | Memoria máx. (MB) |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| 2026-12-09 08:45 | 30 | 18,8 | 14,5–26,3 | 1 | nominal | serious | 5 | 170,5 | enchufado | 1537 |
| 2026-12-09 09:21 | 30 | 18,2 | 10,8–28,2 | 8 | serious | serious | 0 | 192,9 | 49,9 | 1512 |
| 2026-12-09 11:59 | 30 | 19,3 | 16,7–21,1 | 0 | nominal | serious | 8 | 153,8 | 30,0 | 694 |

Son tres pasadas únicas en condiciones distintas (carga, temperatura de partida, comprobación automática): describen lo ocurrido, no permiten un contraste estadístico entre ellas.

## Distancia y obstáculos (V03)

**Sin medidas.** `distancia.csv`: 0 de 30 filas rellenas; `ancla.csv`: 0 de 10 filas rellenas; `obstaculos.csv`: 0 de 26 filas rellenas. RF-03 (distancia, dirección y ancla) y RF-06 (aviso de obstáculos) quedan sin verificar.

## Escenarios de búsqueda (V05)

**Sin datos.** No hay búsquedas con escenario en las exportaciones ni hoja de intentos. La comparación entre condiciones y el objetivo de 60 búsquedas con los ojos vendados quedan sin verificar.
