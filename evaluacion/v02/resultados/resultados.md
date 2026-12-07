# Resultados de la evaluación de la detección (V02)

Generado por `evaluar_deteccion.py`; no editar a mano. Detector de la app (YOLOE-26 L pal8, Core ML) con los vectores y umbrales de `consultas.json`; de cada imagen se toma la detección de mayor puntuación.

## COCO/LVIS, partición de evaluación

114 objetos con al menos 20 positivas y 100 negativas; 59406 inferencias. Medias por objeto.

| Umbral | Exhaustividad | Alarmas falsas | Errores de posición | Objetos con alarmas > 2 % |
|---|--:|--:|--:|--:|
| Calibrado por objeto (seguimiento) | 0,560 | 1,6 % | 10,2 % | 35 |
| 1,5 × calibrado (localización) | 0,484 | 0,9 % | 7,6 % | 11 |
| Común de 0,25 | 0,494 | 1,4 % | 8,3 % | 25 |

Objetos con menor y mayor exhaustividad (umbral calibrado):

| Objeto | Umbral | Positivas | Exhaustividad | Alarmas falsas | Errores de posición |
|---|--:|--:|--:|--:|--:|
| lata | 0,455 | 83 | 0,01 | 3,8 % | 3,8 % |
| tabaco | 0,140 | 38 | 0,03 | 3,6 % | 10,5 % |
| pañuelos de papel | 0,115 | 48 | 0,04 | 2,3 % | 22,5 % |
| gorra | 0,100 | 348 | 0,12 | 0,0 % | 0,3 % |
| báscula | 0,100 | 37 | 0,14 | 0,0 % | 5,6 % |
| reloj de pared | 0,165 | 400 | 0,14 | 2,2 % | 5,5 % |
| llaves | 0,115 | 43 | 0,16 | 0,5 % | 40,0 % |
| pendientes | 0,100 | 359 | 0,19 | 0,6 % | 12,3 % |
| calcetines | 0,110 | 378 | 0,23 | 2,8 % | 7,4 % |
| gafas de sol | 0,100 | 378 | 0,24 | 1,7 % | 2,4 % |
| copa | 0,280 | 400 | 0,82 | 1,0 % | 5,0 % |
| ratón | 0,115 | 337 | 0,84 | 1,2 % | 6,5 % |
| microondas | 0,165 | 232 | 0,85 | 1,7 % | 5,2 % |
| tarro | 0,135 | 62 | 0,87 | 0,7 % | 5,7 % |
| guantes | 0,100 | 382 | 0,88 | 0,7 % | 5,5 % |
| almohada | 0,260 | 399 | 0,89 | 0,6 % | 5,3 % |
| portátil | 0,250 | 400 | 0,90 | 1,7 % | 3,2 % |
| taburete | 0,275 | 63 | 0,90 | 2,9 % | 0,0 % |
| cafetera | 0,170 | 46 | 0,91 | 1,2 % | 6,5 % |
| plato | 0,375 | 361 | 0,92 | 0,6 % | 2,6 % |

## ORBIT (vídeos de personas ciegas o con baja visión)

365 vídeos de 59 personas, 145857 fotogramas (6629 sin el objeto en la imagen). «Confirmada» aplica el filtro temporal de la app (localizar: 1,5 × umbral en 5 de 8; seguir: umbral en 3 de 5).

| Objeto | Vídeos | Personas | Umbral | Exhaustividad por fotograma | Errores de posición | Exhaustividad confirmada | Confirmada en otro sitio | Vídeos localizados | Primera localización errónea | Mediana hasta localizar (s) |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| auriculares | 65 | 28 | 0,100 | 0,04 | 8,8 % | 0,03 | 6,1 % | 15 % | 18 % | 5,4 |
| llaves | 60 | 31 | 0,115 | 0,23 | 9,0 % | 0,17 | 3,7 % | 58 % | 13 % | 4,2 |
| mando | 55 | 27 | 0,210 | 0,45 | 16,9 % | 0,40 | 15,7 % | 76 % | 20 % | 0,9 |
| cartera | 53 | 21 | 0,245 | 0,23 | 1,5 % | 0,20 | 0,7 % | 32 % | 2 % | 2,3 |
| móvil | 27 | 13 | 0,145 | 0,25 | 0,3 % | 0,21 | 0,1 % | 33 % | 0 % | 2,0 |
| gafas de sol | 25 | 12 | 0,100 | 0,15 | 0,0 % | 0,11 | 0,0 % | 52 % | 0 % | 1,8 |
| mochila | 23 | 9 | 0,315 | 0,12 | 1,5 % | 0,06 | 0,5 % | 30 % | 9 % | 5,2 |
| taza | 20 | 13 | 0,565 | 0,37 | 6,3 % | 0,31 | 5,7 % | 60 % | 10 % | 2,8 |
| gafas | 12 | 7 | 0,410 | 0,07 | 3,3 % | 0,04 | 2,7 % | 42 % | 8 % | 0,2 |
| zapato | 12 | 7 | 0,130 | 0,10 | 20,9 % | 0,08 | 17,9 % | 50 % | 25 % | 1,4 |
| botella | 7 | 5 | 0,655 | 0,34 | 28,0 % | 0,00 | 0,0 % | 0 % | 0 % | n/d |
| ratón | 3 | 2 | 0,115 | 0,52 | 1,5 % | 0,43 | 1,5 % | 100 % | 0 % | 0,1 |
| portátil | 2 | 1 | 0,250 | 0,67 | 1,0 % | 0,62 | 0,7 % | 100 % | 0 % | 1,7 |
| cojín | 1 | 1 | 0,100 | 0,24 | 4,0 % | 0,00 | 1,1 % | 100 % | 100 % | 9,1 |
| **Total** | 365 | 59 | n/d | 0,22 | 7,4 % | 0,17 | 5,1 % | 44 % | 11 % | 2,2 |

Alarmas falsas en los fotogramas sin el objeto: 8,4 %.
