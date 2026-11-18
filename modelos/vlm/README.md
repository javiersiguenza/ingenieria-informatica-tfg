# Ruta lenta: modelo de visión y lenguaje en el iPhone (tarea D14, RF-07)

La ruta lenta responde bajo demanda a dos preguntas, sin conexión y sin que la imagen salga del
teléfono (AD-01, AD-10):

- **«¿Es esto?»**: ¿lo que señala el detector (o, sin detección, lo que hay delante del móvil) es el
  objeto que se busca? Respuesta de sí o no.
- **«¿Qué hay delante?»**: descripción en una frase, en inglés, que el framework Translation pasa
  al español en el dispositivo.

En la app se piden con los botones «¿Es esto?» y «¿Qué hay?» o por voz («¿es esto?», «compruébalo»,
«¿qué hay delante?», «¿qué ves?»). Mientras el modelo responde se pausan el detector y el guiado; el
aviso de obstáculos sigue activo. En las métricas solo queda el veredicto (sí, no o dudoso), si había
detección y el tiempo; nunca la imagen, la pregunta ni la respuesta en texto.

## Cómo se eligió el modelo

La duda que resuelve «¿es esto?» es la de una detección que la app ya ha dado por buena. Por eso el
conjunto de prueba no son fotos cualquiera, sino **las detecciones reales del detector de la app**
(YOLOE-26 L pal8 con el umbral calibrado de cada objeto, D04) en la partición de calibración de
COCO/LVIS (`preparar_verificacion.py`):

- *acierto* (la respuesta correcta es «sí»): la detección supera el umbral y coincide (IoU ≥ 0,5)
  con una caja anotada del objeto;
- *alarma falsa* (la respuesta correcta es «no»): supera el umbral y el objeto no está en la imagen,
  o está anotado de forma exhaustiva y la caja no coincide.

Hasta 8 de cada clase por objeto, en los 134 objetos con al menos 3 de cada: **2125 recortes, 1061
aciertos y 1064 alarmas falsas** (precisión del detector en el conjunto ≈ 0,50 por construcción).
Cada recorte es la caja con un 50 % de margen por lado (mínimo 128 px), lo mismo que recorta la app
(`Nucleo/PreguntaVisual.swift`). A cada modelo se le pregunta «Is this a <objeto>? Answer yes or
no.» con temperatura 0 (`evaluar_vlm.py`, con mlx-vlm en el Mac: la misma biblioteca de base que MLX
Swift en el iPhone). La latencia del Mac solo compara modelos entre sí; la del iPhone se mide en la
propia app.

```bash
poc/.venv/bin/python modelos/vlm/preparar_verificacion.py          # recortes + manifiesto (~30 s)
uv run modelos/vlm/evaluar_vlm.py --modelo mlx-community/SmolVLM2-500M-Video-Instruct-mlx --nombre smolvlm2-500m-bf16
uv run --with torch --with timm modelos/vlm/evaluar_vlm.py --modelo mlx-community/FastVLM-0.5B-bf16 --nombre fastvlm-0.5b-bf16
python3 modelos/vlm/resumir_vlm.py                                 # tabla de resultados
```

FastVLM necesita `torch` y `timm` porque su preprocesado en Python viene como código del propio
repositorio del modelo (`processing_fastvlm.py`, revisado: solo prepara la imagen). En el iPhone no
hace falta: MLX Swift LM lo implementa en Swift.

## Resultados

Evaluación del 2026-11-18 en el Mac M5 (2125 recortes; `modelos/resultados/vlm/*.json` guarda cada
respuesta):

| Modelo | Exactitud | Conserva aciertos | Rechaza alarmas | Precisión (antes → después) | Exactitud, cajas < 64 px | Exactitud, cajas ≥ 64 px | ms Mac (mediana) | Memoria MLX (MB) |
|---|---|---|---|---|---|---|---|---|
| SmolVLM2-256M (bf16) | 0,631 | 0,470 | 0,791 | 0,499 → 0,692 | 0,609 (n = 1442) | 0,678 (n = 683) | 529 | 1521 |
| SmolVLM2-500M (bf16) | 0,638 | 0,893 | 0,383 | 0,499 → 0,591 | 0,617 | 0,682 | 597 | 2031 |
| **FastVLM-0.5B (bf16)** | **0,680** | 0,834 | 0,527 | 0,499 → 0,638 | 0,657 | 0,731 | 280 | 2033 |
| **FastVLM-0.5B (8 bits)** | **0,679** | 0,834 | 0,524 | 0,499 → 0,636 | 0,655 | 0,731 | 279 | 1569 |

Lectura:

- **Ningún modelo llega al 80 % de exactitud** que RF-07 fijaba como criterio provisional. El mejor,
  FastVLM-0.5B, acierta el 68 % (73 % cuando el objeto ocupa más de 64 px en la foto original, que es
  el caso de uso: el usuario pregunta cuando ya está cerca). El conjunto es difícil a propósito: son
  las confusiones que el detector ya no ha sabido distinguir (un portátil como «ratón», un bote de
  lápices como «taza»).
- SmolVLM2-500M dice «sí» casi siempre (rechaza solo el 38 % de las alarmas) y SmolVLM2-256M lo
  contrario (descarta más de la mitad de los aciertos). FastVLM es el más equilibrado y el más rápido.
- Cuantizar FastVLM a 8 bits (q_group_size 64, `preparar_vlm.py`) no cambia el resultado (0,680 →
  0,679) y reduce la memoria; 800 MB en disco frente a 1,27 GB.
- Como filtro automático no sirve: rechazaría el 17 % de las detecciones buenas. Por eso en la app
  solo se dice la respuesta, con «parece», y el usuario decide; nunca descarta una detección.

**Modelo elegido (2026-11-18): FastVLM-0.5B a 8 bits.** Licencia de los pesos
*apple-amlr* (solo investigación no comercial): válida para el TFG según P04, los pesos no van al
repositorio. Si el uso dejara de ser de investigación, la alternativa Apache-2.0 es SmolVLM2-500M
(cuatro puntos menos y casi el doble de lento en el Mac).

### En el iPhone 14 Pro Max

| Modelo | 1.ª pregunta tras instalar | Pregunta de sí o no (mediana) | Descripción (48 tokens) | Memoria del proceso | Recarga tras liberar |
|---|---|---|---|---|---|
| **FastVLM-0.5B, 8 bits** (en la app) | 5,1 s (compilación de shaders, una vez; carga 1,4 s) | **1,4 s** (n = 10, máx. 1,41 s) | **1,8 s** | 0,42 → 1,36–1,41 GB (quedan ≈ 1,7 GB) | 1,1 s de carga + 1,5 s |
| SmolVLM2-500M, 8 bits | 6,7 s (compilación de shaders, una vez) | 1,7 s (n = 10) | 4,5 s | 0,55 → 1,24–1,29 GB (quedan ≈ 1,8 GB) | 0,7 s de carga + 1,8 s |

Medido el 2026-11-18 con `-MedirRutaLenta 10` (registros en la consola de la app). Las dos cumplen
el límite de 5 s de RF-07 salvo la primera pregunta después de instalar. Sin la *entitlement* de
memoria ampliada (no disponible con la cuenta gratuita) cabe sin problema. En la medición de FastVLM
la cámara estaba tapada («The image is completely black…»): vale para la latencia, no para la calidad.

Los 6,7 s de la primera pregunta solo ocurren la primera vez después de instalar la app: iOS compila
los *shaders* de Metal y los guarda; en los arranques siguientes la primera pregunta, con la carga del
modelo incluida, tarda 1,8 s (medido con SmolVLM2). Por eso no se precarga el modelo: se carga al primer uso (≈ 0,7–1 s) y se
libera si el sistema avisa de falta de memoria o la app pasa a segundo plano.

## Integrarlo en la app

```bash
uv run modelos/vlm/preparar_vlm.py convertir --modelo <repositorio> --bits 8 --nombre <nombre>
uv run modelos/vlm/preparar_vlm.py app --nombre <nombre>      # → app/BuscaObjetos/Generado/VLM/
cd app && xcodegen generate
```

La carpeta `Generado/VLM` es opcional: sin ella la app compila y funciona sin ruta lenta (los
botones no aparecen y la orden de voz lo dice). Los pesos no se versionan (`.gitignore`).

Medición en el iPhone sin intervención (el teléfono debe estar desbloqueado):

```bash
xcrun devicectl device process launch --device <UDID> --terminate-existing --console \
    com.javiersiguenza.tfg.buscaobjetos -- -MedirRutaLenta 10
```

Hace 10 preguntas de sí o no y una descripción sobre el fotograma de la cámara, libera el modelo y
vuelve a preguntar, y escribe en la consola la latencia, la carga y la memoria del proceso.
