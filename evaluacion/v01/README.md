# Evaluación técnica (tarea V01)

Proyecto desarrollado como parte del **Trabajo de Fin de Estudios del Grado en Ingeniería
Informática de UNIR**.

Mide en el iPhone 14 Pro Max y en el iPad Pro (M1) lo que piden RNF-01, RNF-03, RNF-06 y RF-07:
latencia de cada etapa y de extremo a extremo, fotogramas por segundo, temperatura, batería, latencia
de la ruta lenta y ausencia de tráfico de red durante la búsqueda. Los datos (`datos/`) no se
versionan; las tablas de `resultados/` sí.

| Qué | Cómo se mide | Requisito |
|---|---|---|
| Latencia por etapa y total | La app la registra en cada búsqueda (resumen por etapa); se exporta en Ajustes → Evaluación | RNF-03: p95 del total < 200 ms |
| Fotogramas por segundo | Ídem (`fps_medio` de cada búsqueda) | RF-02 |
| Temperatura, batería y degradación | Medición de resistencia: 30 min de búsqueda sostenida (`-MedirResistencia 30`) | RNF-06 |
| Ruta lenta | `-MedirRutaLenta 10` (latencia de 10 preguntas y memoria) | RF-07 |
| Sin red durante la búsqueda | Modo avión con la sesión iniciada + revisión del código | RNF-01, RNF-07 |

## Protocolo

Antes de empezar: app instalada y con la sesión iniciada, modo de pruebas activado (Ajustes →
Desarrollo) y **ningún escenario elegido** en Ajustes → Evaluación.

### 1. Resistencia (30 min por dispositivo)

1. Batería por encima del 50 %, **desenchufado**, brillo al 50 %, sin funda si la lleva, y el
   dispositivo en reposo 10 minutos antes (estado térmico nominal). Anotar la temperatura de la
   habitación.
2. Apoyarlo en vertical con la cámara trasera hacia una mesa con un ratón a 1–1,5 m (el objeto se
   puede cambiar con `-ObjetoDeMedida taza`; debe estar en el diccionario).
3. Con el dispositivo desbloqueado y en la misma red que el Mac:

```bash
xcrun devicectl device process launch --console --terminate-existing --device <UDID> com.javiersiguenza.tfg.buscaobjetos -- -MedirResistencia 30
```

4. No tocarlo hasta que la consola escriba `[medida resistencia] FIN`. Cada minuto escribe una línea
   con el estado térmico, la batería, los fotogramas por segundo y las latencias del tramo.
5. Copiar el informe al Mac:

```bash
xcrun devicectl device copy from --device <UDID> --domain-type appDataContainer --domain-identifier com.javiersiguenza.tfg.buscaobjetos --source Documents --destination evaluacion/v01/datos/
```

Con `-SinComprobacion` al final de la orden, la misma medición se hace sin la comprobación con el
modelo de visión (el informe lo anota en `comprobacion_automatica`), para separar lo que aporta al
calentamiento.

La medición usa la búsqueda real (detector, obstáculos, vibración, sonido, voz y la comprobación
automática con el modelo de visión si está activada). Cada minuto termina una búsqueda como
cancelada y empieza otra; se guardan sin escenario.

### 2. Ruta lenta

Con la cámara hacia el ratón:

```bash
xcrun devicectl device process launch --console --terminate-existing --device <UDID> com.javiersiguenza.tfg.buscaobjetos -- -MedirRutaLenta 10
```

Copiar la línea `[medida ruta lenta] FIN` a `datos/ruta_lenta_<dispositivo>.txt`.

### 3. Latencia en uso real

Sale de las búsquedas de los escenarios (V05) y de los tramos de resistencia. Al terminar, exportar
en Ajustes → Evaluación → «Exportar las métricas» y guardar el fichero en `datos/`.

### 4. Sin red (RNF-01 y RNF-07)

1. Con la sesión iniciada y el par de idiomas ya descargado, activar el modo avión.
2. Hacer tres búsquedas: un objeto del diccionario, uno con atributo («la taza roja») y uno fuera
   del diccionario. Usar también «¿es esto?».
3. Anotar en `datos/sin_red.md` si las tres funcionaron y cualquier aviso de la app.

Comprobación en el código (hecha el 2026-12-07): `URLSession` solo aparece en el módulo `Datos`
(`ClientePlataforma`, que usan la cuenta y el envío de métricas), que no interviene en el recorrido de un fotograma, y el
reconocimiento de voz exige `requiresOnDeviceRecognition`.

## Análisis

```bash
python3 evaluacion/v01/analizar_v01.py evaluacion/v01/datos/*.json --desde 2026-11-24
```

Escribe `resultados/resultados.md` (latencia por etapa, veredicto de RNF-03, fotogramas por segundo y
una fila por medición de resistencia) y `resultados/resistencia.png`. `--desde` descarta las
búsquedas anteriores a la corrección del tiempo en segundo plano. Como la app guarda un resumen por
búsqueda y no cada fotograma, la tabla da la mediana de los p50 y el peor de los p95.

Pruebas del análisis: `python3 evaluacion/v01/test_analizar_v01.py`.
