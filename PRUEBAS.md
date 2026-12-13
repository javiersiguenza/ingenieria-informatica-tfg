# Estrategia de pruebas (tarea Q01)

Proyecto desarrollado como parte del **Trabajo de Fin de Estudios del Grado en Ingeniería
Informática de UNIR**. Este documento describe qué se prueba, dónde y cómo; los resultados de
evaluación (precisión, latencia, escenarios) no son pruebas de software y viven en V01–V05.

## Cómo ejecutarlas

```bash
scripts/ejecutar_pruebas.sh              # todo: cabeceras, Python, servidor y Swift con cobertura
scripts/ejecutar_pruebas.sh --sin-swift  # sin el simulador (≈ 2 s)
scripts/auditar_accesibilidad.sh          # auditoría de accesibilidad en el simulador (≈ 7 min; necesita la API local)
```

Sale con código 1 si falla cualquier bloque, para poder usarlo en la integración continua (S07).

## Niveles

| Nivel | Qué cubre | Herramienta | Dónde |
|---|---|---|---|
| Unitarias (lógica pura) | Geometría (letterbox, giro, aspect fill), filtro umbral → tamaño LiDAR → k de n, patrón háptico, árbitro de salida, **modo inspección** (D10: histéresis, plano de apoyo y obstáculo que sobresale por encima del objeto), fusión 3D, textos hablados, diccionario, tokenizador CLIP, **reglas del monitor de obstáculos con mapas de profundidad sintéticos** (fallo seguro), decodificación de la salida del detector y mediana de profundidad, **fin de la búsqueda** (D15: cuándo se pregunta «¿Lo tienes?» y cuándo no —parpadeo del detector, nada delante, móvil apartado, objeto lejos, ruido del LiDAR—, reanudación y pausa entre preguntas, guiado en pausa en el árbitro, frases «lo tengo» / «no» sin confundirlas con peticiones), **ruta lenta** (D14: recorte alrededor de la caja, pregunta, lectura de «yes/no», órdenes de voz «¿es esto?» y «¿qué hay delante?», evento de verificación sin texto), **métricas** (D12: resumen de latencias, registro de una búsqueda, lo que no se guarda, almacén SwiftData en memoria y en disco, lotes, cola de envío con un servidor simulado, cliente HTTP con respuestas simuladas) | Swift Testing | `app/Paquetes/BuscaObjetosKit/Tests/*` en el simulador |
| Unitarias (scripts) | Métricas de detección de las tablas de la memoria (IoU, emparejamiento COCO con estados P/p/N e *iscrowd*, AP de 101 puntos), coherencia de `objetos.csv` | `unittest` | `benchmark/test_metricas.py`, `modelos/diccionario/test_diccionario.py` |
| Integración (app) | Cadena real diccionario → tokenizador → MobileCLIP2-B (Core ML) → YOLOE-26 L (Core ML) → preparación vImage → decodificación → k de n, con fotos COCO convertidas a fotograma 420f del sensor | Swift Testing | `Tests/IntegracionTests` (se omite si faltan modelos o fotos, que no se versionan) |
| Integración (servidor) | Esquema PostgreSQL y migraciones (S01); API de autenticación (S02): alta, sesión, rotación del refresco, borrado, 401 y límites; API de sincronización y de métricas (S03): preferencias, vocabulario, registro de instalaciones, lotes sin duplicados, rechazo de texto libre y escenarios; supresión de las métricas de una instalación (S08); paneles de Grafana (S04): vistas, usuario de solo lectura y cada consulta de cada panel ejecutada con ese usuario; panel de administración (migración 0004): estado de las sesiones y cuentas, instalaciones y recepciones, que ninguna vista expone emails, hashes ni texto de los objetos personales ni cruza cuentas con métricas; composición completa (S05) resuelta por Docker y Caddy sin arrancarla; scripts de despliegue en el VPS (S06): `.env` generado, ajustes del VPS, bastionado y exclusiones de la copia; conservación (S09): plazos de los registros, purga de las métricas, agregados y recepción cerrada; usuario de mínimos privilegios de la API (S10): todas las pruebas de la API se conectan con él y se comprueba lo que no puede hacer; panel de administración propio (A01–A04): entrada en dos pasos, segundo factor, CSRF, acciones auditadas y canal en directo (eventos, que no renueva la sesión y se cierra al caducar) | `pytest` + PostgreSQL temporal | `servidor/tests` (se omiten sin base de datos: `docker compose -f servidor/compose.desarrollo.yml up -d`) |
| Vocabulario personal | Alias frente al diccionario y a las órdenes, descripción → inglés, umbral heredado y origen `personal` (`ConsultaTests/ObjetoPersonalTests`); cambios sin red, carreras durante la sincronización, conflictos, cambio de cuenta y almacén (`DatosTests/VocabularioTests`); dos teléfonos contra la API real con `TEST_RUNNER_PLATAFORMA_URL` |
| Privacidad (D16) | El envío solo se activa con el consentimiento del texto vigente y desactivarlo lo retira; «Borrar mis métricas» con servidor simulado: borrado completo, sin envíos previos, 401 como ya borrada y sin red (no borra nada del teléfono); los textos informativos contienen lo que pide el art. 13 y los plazos del servidor (`DatosTests/EnvioTests`, `DatosTests/TextoDePrivacidadTests`) |
| Evaluación (D17) | Etiqueta de escenario en las búsquedas (también la que está en curso al cambiarlo), recuerdo entre arranques, escenarios pedidos solo con el envío activado, token caducado, escenario que ya no existe y sin red; exportación con el formato de los lotes, sin búsquedas abiertas y sustituyendo la anterior (`DatosTests/EvaluacionTests`); lista de escenarios y `escenario_desconocido` contra la API real en `ExtremoAExtremoTests` (también contra la plataforma desplegada, con `TEST_RUNNER_PLATAFORMA_URL=https://…`: la prueba borra al final la instalación que crea); pantalla de evaluación en la auditoría de accesibilidad (`BuscaObjetosUITests`) |
| Operaciones del panel (A07) | Historial de copias y de despliegues leído y validado (líneas rotas o con HTML no llegan a la página), copia pedida desde el panel (fichero vacío, auditada, sin repetir ni con una reciente, con sesión y CSRF), alertas de Inicio, simulación de la purga que cuenta sin borrar y usuario del panel sin permiso para purgar; `copia_seguridad.sh` con un Docker simulado (restauración de prueba correcta, fallida y copia que falla) y el receptor de despliegues (`servidor/tests/test_operaciones.py`) | `pytest` + PostgreSQL temporal | La restauración de prueba real se comprobó con el PostgreSQL de desarrollo y en el VPS; el despliegue fallido solo se ejecuta en Linux (necesita `flock`); las unidades de systemd solo se comprueban en el VPS |
| Registros y configuración remota (A05, A06, A08) | Servidor: la línea de cada petición lleva la ruta como plantilla y nunca el email, la contraseña ni un token; resumen del email en los inicios fallidos; consultas a Loki con un Loki simulado (filtros, líneas ilegibles, Loki caído sin romper la página); página de seguridad; configuración remota pública, limitada por IP, validada y auditada al cambiarla; Loki y Alloy en la composición sin puertos publicados (`servidor/tests/test_observabilidad.py`, `test_composicion.py`, `test_despliegue.py`). App: lectura sin credenciales, comparación de versiones, copia en el teléfono, avisos dichos una sola vez y valor por defecto que no pisa lo elegido en Ajustes (`DatosTests/ConfiguracionRemotaTests`, `InterfazTests/AjustesTests`) | `pytest` + Swift Testing | El recolector (Alloy leyendo journald) solo se comprueba en el VPS |
| Contrato app ↔ servidor | El lote que genera el código de la app para una búsqueda de ejemplo es un fichero versionado (`servidor/tests/contrato/lote_de_la_app.json`): la app comprueba que sigue generándolo y el servidor lo envía a la API y lo lee con las vistas de los paneles. Además, prueba de extremo a extremo desde el simulador contra la API real (registro, envío, reenvío, rechazo de texto libre y supresión), que solo se ejecuta si se indica `TEST_RUNNER_PLATAFORMA_URL` | Swift Testing + `pytest` | `Tests/DatosTests` (`ContratoTests`, `ExtremoAExtremoTests`) y `servidor/tests/test_contrato_app.py` |
| Despliegue | Plataforma en marcha vista desde fuera: certificado, redirección a HTTPS, cabeceras, rutas no publicadas, 401, 413, paneles con inicio de sesión, puertos internos cerrados y límite por IP que no se esquiva con `X-Forwarded-For` | `servidor/comprobar_despliegue.py` (biblioteca estándar) | Contra la composición local (S05) y contra el VPS (S06) |
| Modelo de la ruta lenta (D14) | Exactitud de cada VLM candidato en «¿es esto?» con las detecciones reales del detector en COCO/LVIS (2125 recortes) | mlx-vlm en el Mac | `modelos/vlm/evaluar_vlm.py` |
| Accesibilidad (D11) | Auditoría del Accessibility Inspector (`performAccessibilityAudit`: contraste, Dynamic Type, texto recortado, zonas táctiles, descripciones, rasgos) en las 16 pantallas, con letra normal y con la mayor de accesibilidad (AX5), recorriendo la app como un usuario nuevo contra la API local; falla con cualquier incidencia no aceptada (informe en `app/AUDITORIA_ACCESIBILIDAD.md`) | XCUITest | `app/BuscaObjetosUITests`, con `scripts/auditar_accesibilidad.sh` |
| Evaluación técnica (V01) | Resumen de un tramo de la medición de resistencia, batería por hora, peor estado térmico y caída de fotogramas (`DatosTests/ResistenciaTests`); tablas del análisis con casos calculados a mano y con el lote de contrato de la app | Swift Testing + `unittest` | `evaluacion/v01/test_analizar_v01.py` |
| Distancia y obstáculos (V03) | Tolerancia de RF-03, error por tramo, dirección, duración del ancla y del destello, avisos y fallo seguro a partir de las hojas de medidas, con casos calculados a mano y con las plantillas | `unittest` | `evaluacion/v03/test_analizar_v03.py` |
| Detección (V02) | Tasas por objeto con positivas y negativas, réplica del filtro temporal de la app (localizar 5 de 8, seguir 3 de 5) y resumen por vídeo, con puntuaciones sintéticas (`evaluacion/v02/test_evaluar_deteccion.py`) | pytest | Mac |
| Análisis de resultados (V04) | Intervalo de Wilson, Fisher exacto, bootstrap, permutaciones y Spearman con valores conocidos; resumen de las pasadas de resistencia, lectura de las exportaciones y de la hoja de intentos, contrastes entre escenarios e informe cuando faltan datos | `unittest` | `evaluacion/v04/test_analizar_v04.py` |
| En el dispositivo | Lo que depende de sensores reales: ARKit, LiDAR, Core Haptics, voz, latencia y temperatura; latencia y memoria del VLM con `-MedirRutaLenta N`; temperatura, batería y fotogramas por segundo en una búsqueda sostenida con `-MedirResistencia N` (protocolo en `evaluacion/v01/README.md`) (MLX no tiene GPU en el simulador) | Pruebas manuales guiadas y registros de la app | iPhone 14 Pro Max (V01, V03, V05) |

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

## Resultado actual (2026-11-13)

- Swift: **199 pruebas superadas**, 0 fallidas, 1 omitida (la de extremo a extremo, que necesita la API en marcha). Incluye las 3 de integración con 7 casos, las de D07, D08 y D09 y las 58 de métricas (D12).
- Python: 24 pruebas (13 de métricas de detección, 11 del diccionario).
- Servidor: 524 pruebas (2026-12-03): 21 de la composición completa (S05; se omiten sin Docker), 36 del despliegue (S06, S09), 6 de la purga (S09), 31 de esquema (S01), 48 de autenticación (S02; 19 sin base de datos), 102 de sincronización, métricas y supresión (S03, S08), 166 de los paneles de Grafana (S04), 29 del panel de administración de Grafana (S11), 49 del panel de administración propio (A01–A04: TOTP con el vector de RFC 6238, permisos del rol `admin_gestion`, auditoría inalterable, bloqueos, CSRF y origen, cabeceras, cada página y cada acción crítica), 5 del contrato con la app (D12) y 29 del usuario de la API (S10). Las demás necesitan el PostgreSQL de desarrollo en marcha.
- Cobertura de líneas del paquete Swift: **75 %**. La lógica pura, el detector y las métricas (grabador,
  almacén, cola y cliente) están por encima del 92 %; quedan al 0 % los adaptadores de hardware
  (`GuiaHaptica`, `GuiaSonora`, `Locutor`, `SesionAR`, `AnclaDeObjeto`, `ReconocedorDeVozSpeech`, el
  llavero y la parte ARKit de `MonitorDeObstaculos`), que solo se pueden ejercitar en el dispositivo.
  Por eso las reglas se separan de los adaptadores: el monitor de obstáculos se dividió en
  `AnalisisDeObstaculos` (puro, 100 %) y el adaptador de ARKit. El módulo `Interfaz` (coordinador y
  pantallas) no tiene pruebas automáticas: se comprueba en el iPhone.

## Reglas

- Toda lógica nueva que no necesite hardware va en un tipo puro con pruebas (definición de hecho de
  la metodología, apartado 3.3.4 de la memoria).
- Las pruebas no usan ni versionan imágenes de terceros ni fotos propias: las fotos COCO se leen de
  `datos/coco_lvis/imagenes` (T01), fuera del control de versiones.
- Los umbrales de las pruebas salen de medidas documentadas (D02, D05) o de casos calculados a mano.
