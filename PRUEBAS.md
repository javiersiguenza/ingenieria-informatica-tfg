# Estrategia de pruebas (tarea Q01)

Proyecto desarrollado como parte del **Trabajo de Fin de Estudios del Grado en Ingeniería
Informática de UNIR**. Este documento describe qué se prueba, dónde y cómo; los resultados de
evaluación (precisión, latencia, escenarios) no son pruebas de software y viven en V01–V05.

## Cómo ejecutarlas

```bash
scripts/ejecutar_pruebas.sh              # todo: cabeceras, Python, servidor y Swift con cobertura
scripts/ejecutar_pruebas.sh --sin-swift  # sin el simulador (≈ 2 s)
```

Sale con código 1 si falla cualquier bloque, para poder usarlo en la integración continua (S07).

## Niveles

| Nivel | Qué cubre | Herramienta | Dónde |
|---|---|---|---|
| Unitarias (lógica pura) | Geometría (letterbox, giro, aspect fill), filtro umbral → tamaño LiDAR → k de n, patrón háptico, árbitro de salida, fusión 3D, textos hablados, diccionario, tokenizador CLIP, **reglas del monitor de obstáculos con mapas de profundidad sintéticos** (fallo seguro), decodificación de la salida del detector y mediana de profundidad | Swift Testing | `app/Paquetes/BuscaObjetosKit/Tests/*` en el simulador |
| Unitarias (scripts) | Métricas de detección de las tablas de la memoria (IoU, emparejamiento COCO con estados P/p/N e *iscrowd*, AP de 101 puntos), coherencia de `objetos.csv` | `unittest` | `benchmark/test_metricas.py`, `modelos/diccionario/test_diccionario.py` |
| Integración (app) | Cadena real diccionario → tokenizador → MobileCLIP2-B (Core ML) → YOLOE-26 L (Core ML) → preparación vImage → decodificación → k de n, con fotos COCO convertidas a fotograma 420f del sensor | Swift Testing | `Tests/IntegracionTests` (se omite si faltan modelos o fotos, que no se versionan) |
| Integración (servidor) | Esquema PostgreSQL y migraciones (S01); API de autenticación (S02): alta, sesión, rotación del refresco, borrado, 401 y límites; API de sincronización y de métricas (S03): preferencias, vocabulario, registro de instalaciones, lotes sin duplicados, rechazo de texto libre y escenarios; supresión de las métricas de una instalación (S08); paneles de Grafana (S04): vistas, usuario de solo lectura y cada consulta de cada panel ejecutada con ese usuario; composición completa (S05) resuelta por Docker y Caddy sin arrancarla | `pytest` + PostgreSQL temporal | `servidor/tests` (se omiten sin base de datos: `docker compose -f servidor/compose.desarrollo.yml up -d`) |
| Despliegue | Plataforma en marcha vista desde fuera: certificado, redirección a HTTPS, cabeceras, rutas no publicadas, 401, 413, paneles con inicio de sesión, puertos internos cerrados y límite por IP que no se esquiva con `X-Forwarded-For` | `servidor/comprobar_despliegue.py` (biblioteca estándar) | Contra la composición local (S05) y contra el VPS (S06) |
| En el dispositivo | Lo que depende de sensores reales: ARKit, LiDAR, Core Haptics, voz, latencia y temperatura | Pruebas manuales guiadas y registros de la app | iPhone 14 Pro Max (V01, V03, V05) |

### Qué comprueban las pruebas de integración

- **Diccionario ↔ codificador:** los 145 vectores precalculados en Python (PyTorch) coinciden con los
  que calcula el codificador Core ML de la app (coseno ≥ 0,999; los objetos con varias formulaciones,
  como «mug|cup», contra su promedio). Detecta que alguien regenere uno sin el otro.
- **Detección en fotos reales:** taza, botella, portátil y ratón en cuatro fotos verticales de la
  partición de evaluación de T01; la detección se confirma en el tercer fotograma (no antes) y su caja
  solapa la anotada con IoU ≥ 0,5.
- **Ausentes:** en la foto del ratón, la mochila y la botella (ausencia verificada por COCO) no se
  confirman en cinco fotogramas.

**Hallazgo (2026-11-12):** en el simulador de iOS los dos modelos devuelven vectores y puntuaciones
a cero con las unidades por defecto (GPU emulada); con `.cpuOnly` dan el resultado correcto. Las
pruebas de integración fuerzan CPU; la app en el dispositivo no cambia. El simulador sirve para
comprobar la corrección, no la latencia (eso se mide en el iPhone, V01).

## Resultado actual (2026-11-12)

- Swift: **142 pruebas superadas**, 0 fallidas (incluye las 3 de integración con 7 casos y las de D07, D08 y D09: patrones hápticos y sonoros, árbitro multimodal y política de voz).
- Python: 20 pruebas (13 de métricas, 7 del diccionario).
- Servidor: 325 pruebas: 20 de la composición completa (S05; se omiten sin Docker), 31 de esquema (S01), 48 de autenticación (S02; 19 sin base de datos), 102 de sincronización, métricas y supresión (S03, S08) y 124 de los paneles de Grafana (S04). Las demás necesitan el PostgreSQL de desarrollo en marcha.
- Cobertura de líneas del paquete Swift: **78 %**. La lógica pura y el detector están por encima del
  92 %; quedan al 0 % los adaptadores de hardware (`GuiaHaptica`, `Locutor`, `SesionAR`,
  `AnclaDeObjeto` y la parte ARKit de `MonitorDeObstaculos`), que solo se pueden ejercitar en el
  dispositivo. Por eso las reglas se separan de los adaptadores: el monitor de obstáculos se dividió
  en `AnalisisDeObstaculos` (puro, 100 %) y el adaptador de ARKit.

## Reglas

- Toda lógica nueva que no necesite hardware va en un tipo puro con pruebas (definición de hecho de
  la metodología, apartado 3.3.4 de la memoria).
- Las pruebas no usan ni versionan imágenes de terceros ni fotos propias: las fotos COCO se leen de
  `datos/coco_lvis/imagenes` (T01), fuera del control de versiones.
- Los umbrales de las pruebas salen de medidas documentadas (D02, D05) o de casos calculados a mano.
