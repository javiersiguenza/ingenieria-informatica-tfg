# Evaluación de la distancia y del aviso de obstáculos (tarea V03)

Proyecto desarrollado como parte del **Trabajo de Fin de Estudios del Grado en Ingeniería
Informática de UNIR**.

Comprueba con una cinta métrica los criterios de RF-03 y RF-06:

| Requisito | Criterio |
|---|---|
| RF-03, distancia | Error ≤ 5 cm o ≤ 10 % entre 0,3 y 3 m |
| RF-03, dirección | Izquierda, delante o derecha correcta en ≥ 90 % de las medidas |
| RF-03, ancla | Se conserva ≥ 10 s con el objeto fuera del encuadre |
| RF-06, aviso | Obstáculo a menos de 1 m avisado en ≥ 90 % de las pruebas |
| RF-06, fallo seguro | Ningún «camino libre» con la cámara tapada o apuntando al suelo |

Las medidas se apuntan a mano en tres hojas CSV (separador `;`, coma o punto decimal) y
`analizar_v03.py` calcula las tablas. Las hojas rellenas (`datos/`) no se versionan; las plantillas
(`plantillas/`) y las tablas de `resultados/` sí.

## Material

Cinta métrica, cinta adhesiva para marcar el suelo, un trípode o una pila de libros para apoyar el
iPhone a 1,2 m de altura, un objeto del diccionario (el ratón) y un obstáculo grande (una silla o
una caja). En la app: modo de pruebas activado (Ajustes → Desarrollo) para ver en el panel
«Guiando: ratón a 0,85 m», «Ancla 3D: 0,85 m · +12° horiz.» y «Obstáculo: 0,62 m».

Copiar las plantillas antes de empezar:

```bash
mkdir -p evaluacion/v03/datos && cp evaluacion/v03/plantillas/*.csv evaluacion/v03/datos/
```

## 1. Distancia y dirección (`distancia.csv`, 30 medidas)

1. Marcar en el suelo la posición del iPhone y, delante, seis distancias: 0,3, 0,5, 1, 1,5, 2 y 3 m,
   medidas desde la cámara trasera hasta el centro del objeto.
2. En cada distancia, colocar el objeto en cinco posiciones: delante, 20° a la izquierda, 20° a la
   derecha, 40° a la izquierda y 40° a la derecha (a 1 m, 20° son 36 cm de lado y 40° son 84 cm; a
   otras distancias, lado = distancia × tangente del ángulo). A partir de ±12° la app debe decir
   «a tu izquierda» o «a tu derecha».
3. Pedir «ratón», esperar a que lo localice y apuntar una fila: distancia real, lado real
   (`izquierda`, `delante`, `derecha`), distancia que muestra el panel y dirección que dice la app.
   Si no lo localiza en 20 s, dejar vacías las dos últimas columnas.

## 2. Ancla y recuerdo (`ancla.csv`, 10 medidas)

1. Con el objeto localizado a 1 m durante al menos 5 s, girar el iPhone 90° para que salga de la
   imagen y poner en marcha un cronómetro.
2. Apuntar cuántos segundos sigue indicando la posición (hasta «lo he perdido») y si la dirección
   que dice mientras tanto es la correcta (`si` o `no`). Repetir cinco veces.
3. Destello: enseñar el objeto menos de medio segundo (pasar la cámara por delante sin detenerse),
   apartarla y apuntar cuántos segundos tarda en dejar de indicarlo (0 si no llegó a localizarlo).
   Repetir cinco veces, con `tipo` = `destello`.

## 3. Obstáculos (`obstaculos.csv`, 26 pruebas)

1. Avance hacia un obstáculo: caminar despacio hacia la silla desde 2,5 m con el iPhone a la altura
   del pecho. Al sonar el aviso de precaución, pararse y medir la distancia real de la cámara al
   obstáculo; seguir hasta el aviso de peligro y medir otra vez. Diez repeticiones (veinte filas),
   alternando silla, pared y mesa. Si un aviso no llega a sonar, dejar vacía la distancia.
2. Fallo seguro: tapar la cámara con la mano (tres veces) y apuntar al suelo a los pies (tres veces).
   Apuntar lo que comunica la app: `desconocido`, `peligro`, `precaucion` o `libre`. `libre` es el
   único resultado que incumple el requisito.

## Análisis

```bash
python3 evaluacion/v03/analizar_v03.py evaluacion/v03/datos
```

Escribe `resultados/resultados.md` con el error de distancia por tramo, la tasa de direcciones
correctas, la duración del ancla y del destello, las distancias reales a las que saltan los avisos y
el veredicto de cada criterio. Pruebas: `python3 evaluacion/v03/test_analizar_v03.py`.

El tiempo de análisis de obstáculos por fotograma (< 20 ms) sale de las métricas de la app (etapa
`obstaculos`, tabla de V01).
