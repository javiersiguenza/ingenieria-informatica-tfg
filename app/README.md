# App iOS — Rastro

La app se llama **Rastro** (nombre visible, icono y textos; ver [`Marca/README.md`](Marca/README.md)).
El proyecto de Xcode, el paquete Swift y el identificador siguen siendo `BuscaObjetos`.

App definitiva del TFG (Grado en Ingeniería Informática, UNIR). Sustituye a la prueba de concepto de
`poc/ios/`, que queda congelada como referencia (AD-17). Licencia: AGPL-3.0-only (ver `LICENSE`).

## Requisitos

- Xcode 16 o posterior, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
- iPhone o iPad con LiDAR e **iOS 18** o posterior (AD-18). En el simulador compila pero no hay
  cámara ni profundidad.
- Firma con cuenta gratuita de Apple (equipo personal); la instalación caduca a los 7 días.

## Compilar e instalar

```bash
cd app
xcodegen generate                 # genera BuscaObjetos.xcodeproj (no se versiona)
open BuscaObjetos.xcodeproj       # elegir el iPhone y pulsar Run
```

Pruebas (unitarias e integración con los modelos, en el simulador; ver `PRUEBAS.md`):

```bash
scripts/ejecutar_pruebas.sh       # desde la raíz del repo: todas, con cobertura por fichero
cd app/Paquetes/BuscaObjetosKit
xcodebuild test -scheme BuscaObjetosKit -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

## Estructura

```
app/
├── project.yml                  proyecto XcodeGen (target de la app, iOS 18)
├── BuscaObjetos/                solo el punto de entrada (@main)
└── Paquetes/BuscaObjetosKit/    paquete Swift con los módulos
    ├── Sources/
    │   ├── Nucleo/              tipos de dominio y lógica pura (sin ARKit ni hardware)
    │   ├── Consulta/            voz → objeto → inglés → vector
    │   ├── Percepcion/          sesión ARKit, detector, filtros, fusión 3D
    │   ├── Seguridad/           monitor de obstáculos con LiDAR (fallo seguro)
    │   ├── Guiado/              árbitro de salida, háptica, sonido y voz
    │   ├── Datos/               métricas locales y cliente de la API
    │   ├── Verificacion/        ruta lenta: VLM en el dispositivo con MLX Swift (D14)
    │   └── Interfaz/            SwiftUI y coordinador de la búsqueda
    └── Tests/                   pruebas con Swift Testing
```

Regla de dependencias: todos los módulos dependen de `Nucleo`; solo `Interfaz` depende del resto, y
ningún módulo de dominio depende de `Interfaz` (arquitectura.md §4). La lógica que se puede probar
sin dispositivo (patrón háptico, confirmación k de n, tamaño físico, árbitro, diccionario) está
separada del código que usa ARKit, Core Haptics o AVFoundation.

## Estado de los componentes

| Componente | Módulo | Estado | Tarea |
|---|---|---|---|
| SesionAR | Percepcion | Hecho (reparte fotogramas y anclas) | D01 |
| MonitorDeObstaculos + AnalisisDeObstaculos | Seguridad | Migrado de la PoC (probado en el iPhone); reglas y fallo seguro separadas de ARKit, con pruebas sobre mapas sintéticos | D01 → D09, Q01 |
| GuiaHaptica, GuiaSonora, Locutor | Guiado | Hecho: la háptica reproduce con Core Haptics el pulso repetido que decide el árbitro (toque seco = guiado, zumbido grave = obstáculo, toque sordo = sin medida fiable), intercala el aviso de precaución y da las señales de hito; la guía sonora (RF-17) emite con `AVAudioEngine` un tono estéreo con cada pulso de guiado (lado = paneo, centrado = altura) y baja el volumen mientras se habla; el locutor aplica `PoliticaDeVoz`. Los patrones se definen en `Nucleo/PatronHaptico` y `Nucleo/PatronSonoro` (puros, con pruebas). Falta ajustar los patrones con las pruebas de escenarios (V05) | D09 |
| ArbitroDeSalida, PoliticaDeVoz | Guiado | Hecho, con pruebas: decide a la vez vibración, sonido, voz y señal de hito. Peligro real > guiado > desconocido > precaución; ritmo por distancia e intensidad por centrado; la precaución se intercala en el guiado sin cortarlo; el sonido calla con peligro real; como máximo una frase de guiado cada 2 s (novedades en cuanto se puede, repetición cada 3 s) y solo el peligro interrumpe; localizado, encontrado y perdido se señalan al instante con vibración y sonido; guiado con el ancla 3D. Modo inspección (RF-18): se entra con el objeto a < 0,6 m y se sale a > 0,75 m; dentro, el obstáculo que no sobresale más de 20 cm por encima del objeto (`Nucleo/ApoyoDelObjeto`, con el plano de ARKit que hay debajo si existe) es su apoyo y ni bloquea ni se anuncia; pared, puerta, ventana, algo pegado a la cámara o lo que sobresale siguen siendo peligro | D09, D10 |
| PatronHaptico, ConfirmacionKdeN, TamanoFisico | Nucleo | Hecho, con pruebas | D01 |
| DetectorYOLOE + PreparadorDeImagen (vImage) | Percepcion | Hecho: YOLOE-26 L pal8, 25,7 MB, 13,1 ms en el iPhone | D02 |
| FiltroDeDetecciones (umbral por objeto) | Nucleo | Con pruebas; umbral común provisional 0,25 hasta calibrar | D04 |
| Fusion3D + PistaDeObjeto (Nucleo), AnclaDeObjeto (Percepcion) | Nucleo / Percepcion | Hecho, con pruebas: caja + profundidad → punto del mundo con la pose del fotograma analizado; punto suavizado, resistente a una medida suelta y que se muda si el objeto aparece 3 veces en otro sitio; `ARAnchor` para seguir las correcciones de ARKit; dirección (izquierda, delante, derecha, detrás) y distancia con el objeto fuera de la imagen; caduca a los 15 s fuera de encuadre o a los 4 s si debería verse y no se ve. Falta medir el error en el iPhone (V03) | D08 |
| DiccionarioDeConsultas | Consulta | Hecho, con pruebas: formato v2 (id, categoría), búsqueda sin tildes con sinónimos y plurales, grupos para el selector; 145 objetos generados por `modelos/diccionario/` (umbral común provisional hasta D04) | D03 |
| TokenizadorCLIP + CodificadorMobileCLIP + CodificadorConDiccionario | Consulta | Hecho, con pruebas: tokenizador BPE idéntico al de Python en 222 casos; MobileCLIP2-B pal8 (65 MB) en CPU + GPU, 20 ms por consulta en el iPhone; diccionario primero y modelo de respaldo. En el modo de pruebas, «Otro objeto (en inglés)…» | D05 |
| ReconocedorDeVozSpeech, ExtractorDeObjetoES, PlanificadorDeVoz (Consulta) + ControladorDeVoz (Interfaz) | Consulta / Interfaz | Hecho, con pruebas (extractor y planificador): Speech es-ES solo en el dispositivo, fin de frase por 1,2 s de silencio; objeto = nombre del diccionario más largo y a la izquierda; colores, tonos, tamaños, edad, forma y material traducidos con tabla («taza roja» → "red mug", vector con el codificador de respaldo); «cancela»; botón «Hablar» y Magic Tap. Banco de 50 frases de RF-01: 50/50. Falta medir el reconocimiento con voz real (V05) | D07 |
| TraductorApple | Consulta | Hecho: framework Translation en el dispositivo (sesión directa, iOS 26+); descarga única del par es→en con `translationTask` la primera vez; el objeto fuera del diccionario se traduce y su vector lo calcula el codificador de respaldo (umbral provisional, sin filtro de tamaño). Falta medir la calidad de la traducción (V02/V05) | D06 |
| GrabadorDeSesion, ResumenDeLatencias, SesionDeMetricas | Datos | Hecho, con pruebas (lógica pura): cada búsqueda se resume en el JSON que admite la plataforma: latencia por etapa (n, media, p50, p95, máximo; `total` = de la captura del fotograma a la señal), hitos (localizado, perdido, recuperado, alcance), avisos de obstáculos y rachas del filtro de tamaño. Nunca imágenes, audio ni lo dicho por el usuario; el nombre del objeto solo si es del diccionario | D12 |
| AlmacenSwiftData, ColaDeEnvio, ClientePlataforma, Llavero, RegistroDeMetricasLocal | Datos | Hecho, con pruebas (salvo el llavero, que solo existe en el dispositivo): las búsquedas se guardan en el teléfono sin red ni cuenta (SwiftData, fuera de la copia de iCloud); el envío es opcional y está desactivado por defecto; lotes de ≤ 20 búsquedas y < 1,5 MB, reintentos con espera creciente, token de dispositivo en el llavero. Sin `PLATAFORMA_URL` solo se guarda. Envío real desde el iPhone comprobado en S06 | D12 |
| TextoDePrivacidad, PantallaPrivacidad | Datos, Interfaz | Hecho, con pruebas de lógica (consentimiento y borrado con un servidor simulado; contenido del art. 13 en los textos). Ajustes → Privacidad: el envío solo se activa tras aceptar el texto informativo (se guarda su versión y la fecha; si el texto cambia, el envío se desactiva hasta volver a aceptarlo); desactivarlo es un toque; «Borrar mis métricas» desactiva el envío, borra la instalación en el servidor (`DELETE /v1/dispositivos/yo`, el 401 cuenta como ya borrada) y después el teléfono; si el servidor no responde no borra nada del teléfono. El alta muestra el resumen y el texto completo de la cuenta. Sin probar en el iPhone ni con VoiceOver | D16 |
| ExportacionDeMetricas, PantallaEvaluacion | Datos, Interfaz | Hecho, con pruebas de lógica (servidor simulado). Ajustes → Evaluación, solo con el modo de pruebas: escenario de evaluación leído de `GET /v1/escenarios` (necesita el envío activado; se recuerda entre arranques; uno que ya no existe en el servidor se quita) con el que se etiquetan las búsquedas que empiecen; exportación a JSON de todas las búsquedas guardadas, con el formato de los lotes, para compartirla con la hoja de compartir de iOS. Auditada con la prueba de accesibilidad y probada contra la plataforma real; sin probar en el iPhone | D17 |
| ConfiguracionRemota, GestorDeConfiguracion (Datos) + AvisoDeLaPlataforma (Interfaz) | Datos / Interfaz | Hecho, con pruebas (servidor simulado y ajustes): al abrirse la app pide `GET /v1/configuracion` sin credenciales, guarda lo recibido y sin red sigue con lo último; un aviso de mantenimiento o una versión mínima recomendada se muestran sobre la pantalla de búsqueda y se dicen una vez por arranque (nunca durante una búsqueda) y no impiden buscar; el valor por defecto de la comprobación con el modelo de visión solo se aplica mientras no se haya cambiado en Ajustes. Sin probar en el iPhone | A08 |
| ClienteDeCuenta, GestorDeCuenta, GestorDeVocabulario, PreparadorDeObjetoPersonal, PantallaCuenta, PantallaMisObjetos | Datos / Consulta / Interfaz | Hecho (D13), con pruebas: cuenta, preferencias y vocabulario personal sincronizados |
| CoordinadorDeBusqueda | Interfaz | Obstáculos + búsqueda por voz (D07) o con selector (modo de pruebas) + estado «fuera de encuadre» con el ancla 3D + registro de métricas de cada búsqueda (D12) + fin de la búsqueda (D15): termina con «encontrado» solo si el usuario lo confirma, «tiempo» a los 3 min y «cancelado» en los demás casos | D07–D10, D12, D15 |
| VigilanteDeFin, FinDeBusqueda | Nucleo | Hecho (D15), con pruebas: pregunta «¿Lo tienes?» y pausa el guiado si algo tapa el objeto al alcance (LiDAR más cerca que su ancla) o si el objeto se mueve > 10 cm en modo inspección; sin respuesta, reanuda al volver a verlo tras 5 s o a los 15 s; no vuelve a preguntar en 10 s. Nunca termina la búsqueda por su cuenta | D15 |
| VerificadorVisual + VerificadorMLX (Verificacion), PreguntaVisual (Nucleo), ControladorDeRutaLenta (Interfaz) | Verificacion / Nucleo / Interfaz | Hecho (Should): ruta lenta bajo demanda con FastVLM-0.5B a 8 bits en MLX Swift. «¿Es esto?» recorta la caja del detector (+50 % por lado) o el centro de la imagen y pregunta sí o no; «¿Qué hay?» describe el fotograma y Translation lo pasa al español. Botones y voz («¿es esto?», «¿qué hay delante?»); el detector y el guiado se pausan mientras responde, los obstáculos no. El modelo se carga al primer uso y se libera con aviso de memoria o en segundo plano. Pregunta, recorte y respuesta con pruebas; el modelo solo se prueba en el iPhone (`-MedirRutaLenta`). Exactitud en COCO/LVIS 68 % (no llega al 80 % provisional de RF-07): ver `modelos/vlm/README.md` | D14 |
| MedicionDeResistencia (Datos), MedidorDeResistencia (Interfaz) | Datos / Interfaz | Hecho: medición de resistencia para la evaluación técnica. Con `-MedirResistencia N [-ObjetoDeMedida nombre]` la app busca el objeto durante N minutos en tramos de un minuto y anota fotogramas por segundo, latencias, estado térmico, batería y memoria en la consola y en `Documents/resistencia_*.json`; el resumen (batería por hora, peor estado térmico, caída de fotogramas) tiene pruebas. Protocolo en `evaluacion/v01/README.md` | V01 |

## Métricas (D12)

Cada búsqueda terminada se guarda en el teléfono (`Application Support/Metricas/metricas.store`). El
panel de pruebas muestra cuántas hay, el resumen de la última («cancelado en 18,4 s · 28,5 fot/s ·
señal p95 41 ms») y el interruptor «Enviar métricas anónimas», desactivado por defecto y sin efecto
mientras no haya plataforma. La dirección de la plataforma es el ajuste `PLATAFORMA_URL` de
`project.yml` (solo HTTPS); se rellena al desplegarla (S06). Qué se guarda y qué no, en la cabecera
de `Sources/Datos/GrabadorDeSesion.swift` y en `servidor/README.md` («Datos de cada tipo de evento»).

Prueba de extremo a extremo contra la API de desarrollo (registro, envío, reenvío sin duplicados,
rechazo de texto libre y supresión), desde el simulador:

```bash
cd servidor && set -a && . ./.env && set +a && uv run uvicorn plataforma.api:crear_app --factory --port 8000
cd app/Paquetes/BuscaObjetosKit && TEST_RUNNER_PLATAFORMA_URL=http://127.0.0.1:8000 xcodebuild test -scheme BuscaObjetosKit -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:DatosTests/ExtremoAExtremoTests
```

### Evaluación (D17)

Para las pruebas de escenarios (V05): crear los escenarios en el servidor
(`python -m plataforma.escenarios crear "…"`, ver `servidor/README.md`), activar en la app el modo
de pruebas y el envío de métricas, y elegir el escenario en Ajustes → Evaluación antes de cada tanda.
Las búsquedas que empiecen desde ese momento llevan `escenario_id` y los paneles las separan por
escenario. Desde la misma pantalla, «Preparar la exportación» escribe
`metricas-AAAAMMDD-HHmm.json` (formato 1: `formato`, `exportado`, `version_app` y `sesiones`, cada
una con el mismo JSON que un lote) y lo ofrece para compartir (AirDrop al Mac, Archivos…). Sirve
para analizar V01 y V05 sin depender de la plataforma; las búsquedas sin terminar no se exportan.

Si la app cambia el contenido de un evento hay que regenerar el lote de contrato que comparten las
pruebas de la app y las del servidor (`servidor/tests/contrato/lote_de_la_app.json`) con
`TEST_RUNNER_REGENERAR_CONTRATO=1 xcodebuild test … -only-testing:DatosTests/ContratoTests` y pasar
después `servidor/tests/test_contrato_app.py`.

## Modelos

Los modelos Core ML no se versionan. El detector (YOLOE-26 L pal8) se genera con `modelos/` y
`preparar_app.py` lo copia a `BuscaObjetos/Generado/` (ver `modelos/README.md`); el codificador de
texto MobileCLIP2-B (pal8) también: `preparar_app.py` copia los dos. Licencias en `THIRD_PARTY_LICENSES.md`.

## Fin de la búsqueda (D15)

La búsqueda solo termina con éxito cuando el usuario lo confirma: botón «Lo tengo» (visible durante
toda la búsqueda), la voz («ya lo tengo», «sí», «lo he encontrado») o el Magic Tap **cuando la app
acaba de preguntar «¿Lo tienes?»** (en el resto de casos el Magic Tap sigue abriendo el micrófono).
Al confirmar suena la señal `terminado`, se dice «Hecho. Búsqueda de … terminada.» y la métrica se
cierra con `resultado = encontrado` y la duración desde el inicio. A los 3 minutos sin confirmar
termina con `resultado = tiempo` (`FinDeBusqueda.tiempoMaximo`).

La pregunta automática (`Nucleo/VigilanteDeFin`) solo pregunta y pausa el guiado (vibración, tono y
frases); los obstáculos se siguen avisando. Indicios: (1) **oclusión al alcance**: el objeto se veía
a < 0,35 m, deja de detectarse y durante 0,6 s el LiDAR mide en el píxel del ancla al menos 5 cm
menos que la profundidad del ancla (la mano delante); (2) **objeto movido**: en modo inspección, tres
medidas seguidas a más de 10 cm del punto de referencia (media de las tres primeras medidas en
inspección). «No» o «sigue buscando» reanudan al momento. La pose de la mano de Vision (tercer
indicio opcional del plan) no se ha implementado. En la pantalla de pruebas la línea «Fin» cuenta las
preguntas por indicio, para comprobar en el iPhone que no saltan en falso. Las preguntas no se
registran en las métricas (el servidor no admite ese evento sin una migración nueva).

## Ruta lenta (D14)

El modelo de visión y lenguaje (FastVLM-0.5B a 8 bits, ≈ 800 MB) no se versiona: lo genera
`modelos/vlm/preparar_vlm.py` en `BuscaObjetos/Generado/VLM/` (ver `modelos/vlm/README.md`). Es
opcional: sin esa carpeta la app compila y funciona sin ruta lenta. Con él la app instalada pasa de
≈ 90 MB a ≈ 0,9 GB (RNF-15 excluye este modelo). Compilar MLX necesita el componente Metal Toolchain
de Xcode (`xcodebuild -downloadComponent MetalToolchain`).

## Interfaz sin vista (D18) y cuenta (D13)

La pantalla principal es una zona táctil a pantalla completa con gestos fijos, iguales con y sin
VoiceOver: doble toque para hablar, un toque para saber dónde está el objeto, mantener pulsado
cuando se tiene, deslizar abajo para cancelar, arriba para «¿es esto?», a la izquierda para
«¿qué hay?» y a la derecha para la ayuda. Ajustes (voz, vibración, sonido, cuenta, métricas, modo de
pruebas) en el botón de la esquina superior derecha; el panel de diagnóstico anterior es el *modo de
pruebas*. Reglas y gestos completos en [`GUIA_INTERACCION.md`](GUIA_INTERACCION.md).

Cuenta opcional (Ajustes → Cuenta): alta, inicio y cierre de sesión y borrado; sincroniza velocidad
de la voz, intensidad de la vibración y sonido de guiado. Token de refresco y email en el llavero,
token de acceso solo en memoria. Sin `PLATAFORMA_URL` la pantalla indica que no está disponible. En
compilaciones de desarrollo se puede probar en el simulador contra la API local lanzando la app con
`-PlataformaURL http://127.0.0.1:8000`; las pruebas de extremo a extremo de la cuenta están en
`DatosTests/CuentaExtremoAExtremoTests` (`TEST_RUNNER_PLATAFORMA_URL=http://127.0.0.1:8000`).

### Vocabulario personal (D13; RF-15, RF-19)

Ajustes → Mis objetos, o «guárdalo como mis gafas de leer» durante una búsqueda (o hasta 30 s después
de encontrarlo). Cada objeto es un nombre y una descripción en inglés, sin fotos ni vectores.

- **Al buscar:** el alias gana al diccionario si empieza antes o no es más corto («gafas de sol» no se
  confunde con un alias «gafas»; «gafas rojas» tampoco). Si la descripción es «atributos + objeto del
  diccionario» conserva su umbral y su tamaño; si no, umbral por defecto. En las métricas el origen es
  `personal` y nunca se guarda el texto (RNF-12).
- **Sincronización:** primero el teléfono (SwiftData), después la cuenta: borrados, subidas y bajada de
  la lista. Se lanza al abrir la app, al volver a primer plano, al entrar y tras cada cambio. Gana la
  última escritura; si dos teléfonos usan el mismo nombre, el segundo pasa a «… 2».
- **Privacidad:** el vocabulario es de una cuenta. Al cerrar la sesión se borra del teléfono salvo que
  quede algo sin subir; si entra otra cuenta, se borra siempre. Borrar la cuenta borra ambos.
- **Limitaciones:** el servidor no guarda la descripción en español, así que se muestra la inglesa; un
  objeto cambiado sin conexión y borrado en otro teléfono reaparece; el nombre solo se compara con
  las mismas palabras («gafa» no encuentra «gafas»); los cambios sin subir se pierden si entra otra cuenta.

## Cabeceras

Cada fichero fuente empieza por:

```swift
// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
```

`scripts/comprobar_cabeceras.sh` lo verifica en todo el repositorio.

## Segundo plano

En segundo plano iOS suspende la app: ese rato no cuenta para el tiempo máximo (3 min activos) ni
para la duración y los fotogramas por segundo de las métricas (`Nucleo/RelojDeBusqueda`). Al volver
antes de 60 s la búsqueda sigue; después termina como cancelada y se dice. Al salir se guarda una copia
abierta, que no se envía; si iOS cierra la app, al abrirla de nuevo queda como cancelada.
