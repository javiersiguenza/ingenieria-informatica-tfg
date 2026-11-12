# Servidor: plataforma de experimentación

Trabajo de Fin de Estudios del Grado en Ingeniería Informática de UNIR. Licencia AGPL-3.0-only.

Parte de servidor del TFG: cuenta opcional (preferencias y vocabulario personal) y métricas
seudónimas de las búsquedas para los paneles de la evaluación. La app funciona entera sin él.

Estado: **modelo de datos y migraciones (S01), API de autenticación (S02), API de sincronización
y de métricas (S03), supresión de las métricas de una instalación (S08) y paneles de Grafana
(S04)**. La composición completa con HTTPS (S05) se añade en la tarea siguiente.

## Contenido

| Ruta | Qué es |
|---|---|
| `plataforma/modelos.py` | Modelos SQLAlchemy 2: descripción del esquema que usará la API |
| `migraciones/versions/` | Migraciones de Alembic, escritas a mano; son las que crean el esquema |
| `plataforma/api.py` | Aplicación FastAPI (`crear_app`) y `GET /v1/salud` |
| `plataforma/autenticacion.py` | Rutas de la cuenta: alta, inicio y cierre de sesión, refresco y borrado |
| `plataforma/sincronizacion.py` | Rutas de la cuenta: preferencias y vocabulario personal |
| `plataforma/metricas.py` | Registro anónimo de instalaciones, envío de métricas por lotes y lista de escenarios |
| `plataforma/escenarios.py` | Orden de consola del supervisor para crear y listar escenarios de las pruebas |
| `plataforma/dependencias.py` | Lo común a las rutas: base de datos, límites y los dos tipos de token |
| `plataforma/seguridad.py` | Argon2id, JWT de acceso y token de refresco, sin base de datos ni HTTP |
| `plataforma/limitador.py` | Límite de peticiones en memoria (ventana deslizante) |
| `plataforma/errores.py` | Formato único de los errores: `{"codigo", "mensaje"}` |
| `plataforma/paneles.py` | Definición de los tres paneles de Grafana; genera los JSON de `grafana/paneles/` |
| `plataforma/lector.py` | Crea el usuario de PostgreSQL de solo lectura con el que se conecta Grafana |
| `plataforma/ejemplo.py` | Carga y borra datos de ejemplo (inventados) para ver los paneles |
| `grafana/provisioning/` | Fuente de datos y proveedor de paneles que Grafana carga al arrancar |
| `grafana/paneles/` | Los tres paneles en JSON (generados; no se editan a mano) |
| `tests/test_esquema.py` | 31 pruebas del esquema contra un PostgreSQL real |
| `tests/test_seguridad.py` | 19 pruebas de contraseñas, tokens y limitador (sin base de datos) |
| `tests/test_autenticacion.py` | 29 pruebas de la API de autenticación contra un PostgreSQL real |
| `tests/test_sincronizacion.py` | 35 pruebas de preferencias y vocabulario |
| `tests/test_metricas.py` | 67 pruebas de dispositivos, lotes de métricas, escenarios y supresión |
| `tests/test_paneles.py` | 124 pruebas de las vistas, el usuario de solo lectura, el ejemplo y cada consulta de cada panel |
| `compose.desarrollo.yml` | PostgreSQL 18 y Grafana 13 para desarrollar en el Mac (solo escuchan en 127.0.0.1) |
| `.env.ejemplo` | Variables de entorno; se copia a `.env`, que no se versiona |

## Uso en local

Requisitos: Docker y [uv](https://docs.astral.sh/uv/). Todo es gratuito y de código abierto.

```bash
cd servidor
cp .env.ejemplo .env                      # y cambiar la contraseña
uv sync                                   # entorno con las dependencias
docker compose -f compose.desarrollo.yml --env-file .env up -d --wait postgres
set -a; . ./.env; set +a
uv run alembic upgrade head               # crea o actualiza el esquema
uv run pytest                             # pruebas (usan una base de datos temporal)
uv run uvicorn plataforma.api:crear_app --factory --port 8000   # API en http://127.0.0.1:8000
```

La API no arranca sin `JWT_SECRETO` (clave de firma de los tokens, al menos 32 bytes): se genera
con `openssl rand -base64 48` y se guarda en `.env`. Con `API_DOCUMENTACION=1` publica la
documentación interactiva en `/v1/docs` (solo para desarrollo).

Otras órdenes: `uv run alembic check` (¿los modelos y las migraciones coinciden?),
`uv run alembic downgrade base` (deshace todo), `uv run alembic upgrade head --sql` (muestra el SQL
sin ejecutarlo), `uv run ruff check . && uv run ruff format .` (estilo).

## API de autenticación (S02)

La cuenta es opcional (RF-14): la app funciona entera sin ella.

| Método y ruta | Autenticación | Respuesta |
|---|---|---|
| `POST /v1/cuentas` | — (5 altas por hora e IP) | 201 con los tokens; 409 `email_en_uso`; 422 `datos_invalidos` |
| `POST /v1/sesiones` | — (10 intentos por minuto e IP) | 200 con los tokens; 401 `credenciales_invalidas` |
| `POST /v1/sesiones/refresco` | token de refresco en el cuerpo | 200 con tokens nuevos; 401 `refresco_invalido` |
| `DELETE /v1/sesiones/actual` | token de acceso | 204; revoca el refresco de esa sesión |
| `DELETE /v1/cuentas/yo` | token de acceso | 204; borra la cuenta y todo lo asociado |
| `GET /v1/salud` | — | 200 `{"estado": "ok"}`; 503 si no hay base de datos |

Cuerpo del alta y del inicio de sesión: `{"email": "...", "contrasena": "..."}`. Tokens:
`{"token_acceso", "tipo": "Bearer", "caduca_en": 900, "token_refresco"}`. Las rutas protegidas
esperan `Authorization: Bearer <token_acceso>` y responden 401 `no_autenticado` sin él. Al superar
un límite, 429 `demasiados_intentos` con la cabecera `Retry-After`.

### Decisiones de la autenticación

| Decisión | Motivo |
|---|---|
| Contraseñas con Argon2id (64 MiB, 3 pasadas, 4 hilos; perfil de RFC 9106) | Función resistente a GPU; el hash incluye sal y parámetros. Si los parámetros suben, el hash se recalcula en el siguiente inicio de sesión |
| Contraseña de 8 a 128 caracteres, sin reglas de composición y distinta del email | La longitud importa más que exigir símbolos (OWASP ASVS); el máximo evita saturar el servidor calculando hashes de textos enormes |
| Token de acceso JWT HS256 de 15 min, con solo `sub`, `fam`, `iat` y `exp` | No hay que consultar el token en cada petición y no lleva datos personales. Solo se acepta HS256 (un token con `alg: none` se rechaza) |
| Token de refresco de 256 bits aleatorios, 30 días, guardado como SHA-256 | Quien lea la base de datos no puede usar los tokens |
| Refresco de un solo uso; reutilizar uno ya usado revoca toda la familia | Si alguien roba un token, él o el usuario legítimo acabarán presentando uno usado y la sesión se cierra |
| Mismo error y mismo trabajo de cálculo si el email no existe o la contraseña falla | No revelar qué emails tienen cuenta al iniciar sesión |
| Límites por IP y 10 fallos por email cada 15 min, en memoria | Frena la fuerza bruta sin añadir otro servicio; exige un único proceso de la API (S05) |
| Los errores de validación no repiten el valor recibido | La respuesta por defecto de FastAPI devolvería la contraseña enviada |

### Limitaciones conocidas

- **El alta revela si un email ya tiene cuenta** (409). Evitarlo exige confirmar el alta por correo
  y la plataforma no envía correo; lo frena el límite de altas por IP.
- **No hay recuperación ni cambio de contraseña**, por el mismo motivo: quien la olvida debe crear
  otra cuenta.
- **El token de acceso no se revoca**: tras cerrar sesión sigue valiendo hasta 15 min (al borrar la
  cuenta deja de valer en el acto, porque se comprueba que la cuenta existe).
- Si la respuesta de un refresco se pierde por la red y la app reintenta con el token anterior, la
  sesión se cierra y hay que volver a entrar: es el precio de detectar tokens robados.
- No se comprueba la contraseña contra listas de contraseñas filtradas.
- Detrás de Caddy, Uvicorn debe arrancar con `--proxy-headers` para que el límite vea la IP real (S05).

## API de sincronización (S03)

Preferencias y vocabulario personal de la cuenta (RF-19, RF-15). Todas las rutas exigen el token de
acceso y actúan sobre «yo»: la cuenta sale del token, nunca de la URL ni del cuerpo.

| Método y ruta | Respuesta |
|---|---|
| `GET /v1/cuentas/yo/preferencias` | 200 con las preferencias; si no se ha guardado nada, los valores de fábrica y `actualizada: null` |
| `PUT /v1/cuentas/yo/preferencias` | 200 con lo guardado. Sustituye las tres a la vez |
| `GET /v1/cuentas/yo/vocabulario` | 200 con la lista de objetos, por orden alfabético de alias |
| `PUT /v1/cuentas/yo/vocabulario/{id}` | 201 si crea, 200 si sustituye; 409 `alias_en_uso`, `vocabulario_lleno` o `identificador_en_uso` |
| `DELETE /v1/cuentas/yo/vocabulario/{id}` | 204, también si el objeto ya no existía |

Preferencias: `{"velocidad_voz": 0–1, "intensidad_haptica": 0–1, "guia_sonora": true|false}`.
Objeto: `{"alias": "mis gafas", "descripcion_en": "black glasses"}` (alias de 1 a 80 caracteres,
descripción de 1 a 120, sin saltos de línea ni otros caracteres de control).

| Decisión | Motivo |
|---|---|
| El `id` de cada objeto (UUID) lo genera la app | La app crea objetos sin conexión y sincroniza después; repetir un `PUT` tras un fallo de red no duplica nada |
| `PUT` completo, sin actualización parcial; gana la última escritura | Con tres preferencias y dos textos por objeto no compensa resolver conflictos campo a campo |
| No viajan vectores ni fotos, solo el alias y la descripción | El vector se recalcula en cada teléfono con el codificador de texto; el servidor no guarda nada derivado de imágenes |
| Alias único por cuenta sin distinguir mayúsculas | Con dos objetos llamados igual la app no sabría cuál buscar |
| Como mucho 200 objetos por cuenta | Acota lo que puede ocupar una cuenta |
| Borrar es idempotente y no distingue «no existe» de «es de otra cuenta» | La app puede reintentar sin tratar errores y no se revela nada de otras cuentas |

## API de métricas (S03, S08)

Métricas seudónimas de las búsquedas (RF-10). No exigen cuenta ni la conocen.

| Método y ruta | Autenticación | Respuesta |
|---|---|---|
| `POST /v1/dispositivos` | — (10 registros por hora e IP) | 201 `{"dispositivo_id", "token_dispositivo"}` |
| `POST /v1/metricas/lotes` | token de dispositivo (30 lotes por minuto) | 200 `{"aceptadas", "repetidas"}`; 422 `datos_invalidos` o `escenario_desconocido` |
| `GET /v1/escenarios` | token de dispositivo | 200 con la lista `[{"id", "nombre"}]` |
| `DELETE /v1/dispositivos/yo` | token de dispositivo | 204; borra la instalación con todas sus búsquedas y eventos |

Registro: `{"modelo": "iPhone15,3", "version_app": "1.0 (12)"}`. El token de dispositivo se envía
como `Authorization: Bearer <token_dispositivo>`, no caduca y solo se entrega en el registro (la app
lo guarda en el llavero). Un lote lleva de 1 a 20 búsquedas, cada una con 500 eventos como mucho:

```json
{"sesiones": [{
  "id": "0b0f4c0e-6c58-4a4e-9a52-3d4b3c0c7f11",
  "inicio": "2026-11-12T10:00:00+01:00",
  "escenario_id": 3,
  "objeto_en": "glasses",
  "origen_vector": "diccionario",
  "resultado": "encontrado",
  "duracion_ms": 18400,
  "fps_medio": 28.5,
  "eventos": [
    {"tipo": "deteccion", "t_ms": 2100, "datos": {"confianza": 0.71, "distancia_m": 1.8}},
    {"tipo": "aviso", "t_ms": 5200, "datos": {"nivel": "peligro", "clase": "mesa"}}
  ]
}]}
```

`escenario_id`, `objeto_en`, `fps_medio` y `eventos` son opcionales. `origen_vector` es
`diccionario`, `codificador` o `personal`; `resultado` es `encontrado`, `cancelado` o `tiempo`; el
`tipo` de un evento es `latencia`, `aviso`, `deteccion` o `verificacion`. En `datos` caben hasta 16
claves (`^[a-z][a-z0-9_]{0,31}$`) con números, booleanos o códigos (`^[a-z0-9_]{1,32}$`).

Los escenarios de las pruebas los crea el supervisor en el servidor, no la app:

```bash
uv run python -m plataforma.escenarios crear "gafas sobre la mesa"   # escribe su id
uv run python -m plataforma.escenarios listar
```

| Decisión | Motivo |
|---|---|
| Token de dispositivo distinto del token de acceso, y cada grupo de rutas acepta solo el suyo | Ninguna petición lleva las dos identidades: el servidor no puede relacionar una cuenta con sus métricas (AD-16) |
| Token de 256 bits aleatorios, guardado como SHA-256, sin caducidad | No identifica a nadie y no hay forma de renovarlo sin cuenta; si se pierde, la app registra una instalación nueva |
| El `id` de cada búsqueda lo genera la app y las ya guardadas se omiten (`ON CONFLICT DO NOTHING`) | Reenviar un lote cuya respuesta se perdió no duplica datos; otro dispositivo tampoco puede sobrescribir una búsqueda ajena |
| Un lote se guarda entero o no se guarda (una sola transacción) | La app marca el lote como enviado o lo conserva, sin estados intermedios |
| Campos desconocidos rechazados (`extra="forbid"`) y `datos` limitado a números y códigos | No hay ningún campo donde quepa texto libre, una ubicación, una imagen o audio (RNF-12) |
| `objeto_en` con otro origen que `diccionario` rechaza el lote | Lo que el usuario dicta o describe no debe salir del teléfono; un fallo de la app se detecta en vez de guardarse |
| Un escenario inexistente rechaza el lote (422 `escenario_desconocido`) | Las búsquedas siguen en el teléfono y no se guarda ninguna sin la etiqueta que necesita la evaluación |
| Escenarios creados por consola, sin ruta de escritura | No existe un usuario administrador y no hace falta crearlo solo para esto |
| Fecha de inicio con zona horaria, entre 2026-01-01 y un día por delante del servidor | Un reloj mal puesto no deja búsquedas fuera del rango de los paneles |

### Supresión de las métricas (S08)

`DELETE /v1/dispositivos/yo` es el derecho de supresión de las métricas (RNF-10, apartado 4.1.5 de
la memoria). Se pide con el mismo token de dispositivo con el que se enviaron, sin cuenta: la
instalación es lo único que el servidor sabe de quien las envió.

- Borra la fila del dispositivo y, por las claves `ON DELETE CASCADE`, sus búsquedas y sus eventos,
  en una sola transacción. No queda ninguna marca de que esa instalación existió y los paneles
  dejan de mostrarla en el momento.
- El token deja de valer: cualquier petición posterior con él, también repetir el borrado, responde
  401. **La app debe tratar ese 401 tras pedir el borrado como «ya está borrado»** (por ejemplo, si
  la respuesta 204 se perdió por el camino) y eliminar el token del llavero.
- Para volver a enviar métricas la app se registra de nuevo y pasa a ser otra instalación, sin
  relación con la anterior.
- Antes de pedir el borrado la app debe vaciar su cola de envíos pendientes (D16): si no, tras un
  nuevo registro reenviaría búsquedas que el usuario pidió suprimir.
- No se borran los escenarios (son del supervisor) ni nada de ninguna cuenta.

Lo que queda fuera: las copias de seguridad del servidor y los registros de acceso con la IP
conservan lo suyo hasta que caducan (S09); la petición de borrado, como cualquier otra, deja una
línea en esos registros.

### Limitaciones conocidas de las métricas

- **El servidor no comprueba que `objeto_en` sea una entrada del diccionario**: se fía de
  `origen_vector` y solo limita el formato (minúsculas, cifras, espacio y guion; 40 caracteres).
  Una app modificada podría enviar ahí otro texto corto. Comprobarlo contra la lista de 145 objetos
  obligaría a actualizar el servidor cada vez que cambie el diccionario de la app.
- La API no impone un esquema por tipo de evento (qué claves lleva una `latencia` o un `aviso`):
  las claves que leen los paneles están en «Datos de cada tipo de evento» y las implementa D12.
- Cualquiera puede registrar instalaciones y enviar métricas inventadas; solo lo frenan los límites
  por IP y por instalación. Para la evaluación se filtra por los dispositivos propios.
- No se limita el tamaño del cuerpo de la petición más allá del número de búsquedas y eventos: el
  tope en bytes se pone en Caddy (S05).
- Quien pierde el token (app desinstalada, llavero borrado) ya no puede suprimir sus métricas por
  la API: el servidor no tiene otra forma de saber cuáles son. Se borran todas al cerrar la
  evaluación (S09).
- Si la supresión coincide en el mismo instante con un lote en curso de la misma instalación, el
  lote puede responder 500 en vez de 401; en ningún caso queda nada guardado.

## Paneles de Grafana (S04)

Paneles del supervisor de las pruebas (RF-11): latencias, tasa de éxito y tiempos por escenario a
partir de lo que envía la app. Grafana OSS 13.2.6, imagen oficial sin modificar (AGPL-3.0, gratuita).

```bash
# En .env: GRAFANA_BD_CLAVE y GRAFANA_ADMIN_CLAVE (p. ej. openssl rand -hex 20), sin «$»
set -a; . ./.env; set +a
uv run alembic upgrade head                 # la migración 0002 crea las vistas de los paneles
uv run python -m plataforma.lector          # usuario de solo lectura para Grafana
docker compose -f compose.desarrollo.yml --env-file .env up -d --wait
uv run python -m plataforma.ejemplo cargar  # opcional: 120 búsquedas inventadas para ver algo
```

Se abre en <http://127.0.0.1:3300> con `GRAFANA_ADMIN_USUARIO` y `GRAFANA_ADMIN_CLAVE` (sin sesión
iniciada no se ve nada: no hay acceso anónimo ni registro). La página de inicio es el primer panel.

| Panel | Qué responde |
|---|---|
| **Resultados de las búsquedas** | Tasa de éxito, tiempo hasta encontrar el objeto (mediana y percentil 90) y hasta localizarlo, por escenario, por objeto y por origen de la consulta; resultado por escenario; búsquedas por día; avisos de obstáculos por nivel y clase; verificaciones; últimas 200 búsquedas |
| **Rendimiento en el dispositivo** | Latencia del fotograma a la señal frente al límite de 200 ms de RNF-03 (peor percentil 95, mediana de los percentiles 95, búsquedas que lo superan), latencia por etapa, fotogramas por segundo y comparación por modelo y versión de la app |
| **Detalle de una búsqueda** | Ficha, línea de tiempo (detecciones, avisos, verificaciones) y latencias de una búsqueda; se llega pulsando su identificador en «Últimas búsquedas» |

Los tres se filtran por intervalo de tiempo (por defecto, 90 días), **Escenario**, **Modelo** y
**Versión**. Para la evaluación se elige el modelo del iPhone propio, lo que deja fuera los datos de
ejemplo (modelo `simulado`) y cualquier envío ajeno.

### Datos de cada tipo de evento

La API admite en `datos` cualquier clave con un número o un código. Los paneles leen estas
(*propuesta*: las fija la app al implementar el registro de métricas, D12; si cambian, se corrige
la vista correspondiente con otra migración):

| Tipo | Cuándo | Claves de `datos` |
|---|---|---|
| `latencia` | Una por etapa al terminar la búsqueda (resumen, no un dato por fotograma) | `etapa` (`preparacion`, `detector`, `filtros`, `fusion`, `arbitro` y `total` = del fotograma a la señal), `n` (fotogramas medidos), `media_ms`, `p50_ms`, `p95_ms`, `max_ms` |
| `deteccion` | Cada hito de la búsqueda | `hito` (`localizado`, `perdido`, `recuperado`, `alcance`), `confianza`, `distancia_m` |
| `aviso` | Cada aviso de obstáculo que se da al usuario | `nivel` (`peligro`, `precaucion`, `desconocido`), `clase` (`mesa`, `pared`, `asiento`, `ninguna`…), `distancia_m` |
| `verificacion` | Cada vez que se acepta o descarta un candidato | `metodo` (`tamano` = filtro de tamaño con LiDAR, `vlm` = ruta lenta), `veredicto` (`aceptado`, `rechazado`), `duracion_ms` |

Los paneles necesitan como mínimo la `latencia` de la etapa `total` con `p95_ms` (límite de
200 ms) y la `deteccion` con `hito = localizado` (tiempo hasta localizarlo). Lo demás es opcional:
una clave que falta, o que llega con otro tipo, deja un hueco en la tabla y no un error.

### Vistas que leen los paneles (migración 0002)

| Vista | Una fila por | Columnas propias |
|---|---|---|
| `panel.busquedas` | búsqueda | datos de la búsqueda, `escenario` («(sin escenario)» si no tiene), `modelo`, `version_app`, `localizado_ms`, `avisos`, `avisos_peligro`, `perdidas` |
| `panel.latencias` | evento `latencia` | `etapa`, `fotogramas`, `media_ms`, `p50_ms`, `p95_ms`, `max_ms` |
| `panel.detecciones` | evento `deteccion` | `hito`, `confianza`, `distancia_m` |
| `panel.avisos` | evento `aviso` | `nivel`, `clase`, `distancia_m` |
| `panel.verificaciones` | evento `verificacion` | `metodo`, `veredicto`, `duracion_ms` |

Todas llevan `inicio`, `escenario`, `modelo` y `version_app`, que es por lo que filtran los paneles.
Las vistas `panel.sesiones` y `panel.eventos` de S01 se conservan.

### Decisiones de los paneles

| Decisión | Motivo |
|---|---|
| Paneles definidos en Python (`plataforma/paneles.py`) y JSON generado y versionado | El SQL se lee y se revisa en un solo sitio; una prueba impide que el JSON y el código se separen |
| Aprovisionamiento por ficheros, paneles no editables desde la web | Levantar la plataforma en una máquina limpia da los mismos paneles (RNF-08); el repositorio es la única fuente |
| Las claves del JSON de los eventos solo las conocen las vistas | Si D12 cambia una clave se corrige una vista, no cada panel |
| Grafana se conecta con un usuario que solo hereda `panel_lectura`, con transacciones de solo lectura, consultas cortadas a los 15 s y 10 conexiones como mucho | El supervisor nunca ve emails, hashes ni tokens (AD-16), y un panel mal escrito no bloquea la base de datos |
| Percentiles entre búsquedas (mediana de los percentiles 95 y peor percentil 95) | La app envía un resumen por búsqueda; con resúmenes no se puede calcular el percentil 95 de todos los fotogramas |
| «Todos» en una variable se sustituye por un valor fijo (`'__todos__'`) | Con la base de datos vacía una lista de valores vacía rompería las consultas (`IN ()`) |
| Sin estadísticas de uso ni comprobación de versiones hacia Grafana Labs | El servidor no hace llamadas a terceros |
| Datos de ejemplo validados con los mismos esquemas que la API | Tienen la forma exacta de lo que enviará la app; se borran con una orden |

### Limitaciones conocidas de los paneles

- **Aún no hay datos reales**: la app no envía métricas hasta D12. Los paneles se han comprobado
  con los datos de ejemplo, que son inventados y no deben usarse en la memoria.
- Las claves de `datos` son una propuesta; hasta que D12 las implemente pueden cambiar.
- Lo buscado solo se conoce si es del diccionario; el resto aparece como «(fuera del diccionario)».
- La composición de desarrollo publica Grafana por HTTP en `127.0.0.1`. El acceso desde fuera, con
  HTTPS y bajo `/paneles/`, es de S05 (hay que comprobar allí el enlace al detalle de una búsqueda,
  que es una ruta absoluta `/d/…`).
- Quien entra en Grafana puede cambiar el valor de una variable en la URL y con ello el SQL que se
  ejecuta; por eso el usuario de la base de datos solo puede leer las vistas.
- Sin alertas: los paneles se consultan, no avisan.

## Modelo de datos

Dos grupos de tablas **sin ninguna clave que los relacione**: quien ve las métricas no puede saber
de qué cuenta son, y enviar métricas no exige tener cuenta.

```mermaid
erDiagram
    cuenta ||--o{ token_refresco : "tiene"
    cuenta ||--o| preferencias : "tiene"
    cuenta ||--o{ objeto_personal : "define"
    dispositivo ||--o{ sesion_busqueda : "registra"
    sesion_busqueda ||--o{ evento : "contiene"
    escenario |o--o{ sesion_busqueda : "agrupa"

    cuenta {
        uuid id PK
        text email UK "en minúsculas"
        text hash_contrasena "solo Argon2id"
        timestamptz creada
    }
    token_refresco {
        uuid id PK
        uuid cuenta_id FK "borrado en cascada"
        uuid familia_id "tokens de un mismo inicio de sesión"
        text hash_token UK "SHA-256"
        timestamptz creado
        timestamptz caduca
        timestamptz revocado "nulo = vigente"
    }
    preferencias {
        uuid cuenta_id PK,FK "borrado en cascada"
        real velocidad_voz "0 a 1"
        real intensidad_haptica "0 a 1"
        boolean guia_sonora
        timestamptz actualizada
    }
    objeto_personal {
        uuid id PK
        uuid cuenta_id FK "borrado en cascada"
        text alias "único por cuenta"
        text descripcion_en
        timestamptz creado
        timestamptz actualizado
    }
    dispositivo {
        uuid id PK "aleatorio"
        text hash_token UK "SHA-256"
        text modelo "iPhone15,3"
        text version_app
        timestamptz registrado
    }
    escenario {
        integer id PK
        text nombre UK
    }
    sesion_busqueda {
        uuid id PK "lo genera la app"
        uuid dispositivo_id FK "borrado en cascada"
        integer escenario_id FK "opcional"
        text objeto_en "solo si es del diccionario"
        text origen_vector "diccionario, codificador, personal"
        text resultado "encontrado, cancelado, tiempo"
        integer duracion_ms
        real fps_medio
        timestamptz inicio
        timestamptz recibida
    }
    evento {
        bigint id PK
        uuid sesion_id FK "borrado en cascada"
        text tipo "latencia, aviso, deteccion, verificacion"
        integer t_ms
        jsonb datos "números, booleanos y códigos"
    }
```

### Decisiones del modelo físico

| Decisión | Motivo |
|---|---|
| Claves `uuid` (`gen_random_uuid()`), salvo `escenario` y `evento` | No se pueden adivinar ni enumerar desde la API; el `id` de la búsqueda lo genera la app, así que reenviar un lote tras un fallo de red no duplica datos |
| Email siempre en minúsculas, con un `CHECK` | Unicidad sin distinguir mayúsculas y sin la extensión `citext` |
| `CHECK` de formato en los hashes (`$argon2id$…`, SHA-256 en hexadecimal) | La base de datos rechaza una contraseña o un token en claro aunque la API tuviera un fallo |
| Valores cerrados (`resultado`, `tipo`…) como `text` + `CHECK`, no `ENUM` | Añadir un valor es una migración sencilla y reversible |
| `ON DELETE CASCADE` desde `cuenta` | El derecho de supresión (RGPD) es un único `DELETE` |
| `familia_id` en los tokens de refresco | Si se presenta un token ya rotado (posible robo) se revoca toda su familia |
| `objeto_en` solo cuando la consulta es del diccionario | Una descripción libre («my insulin pen») podría revelar datos de salud; lo que el usuario escribe no sale del teléfono |
| Función `datos_de_evento_validos` en un `CHECK` de `evento.datos` | El JSON solo admite números, booleanos y códigos cortos: no cabe texto libre |
| Esquema `panel` con vistas y rol `panel_lectura` sin inicio de sesión | Grafana se conectará con un usuario que hereda ese rol: lee las métricas y no puede leer `cuenta` ni los tokens |

Respecto al modelo conceptual de la arquitectura, el físico añade `token_refresco.familia_id` y
`creado`, `dispositivo.hash_token`, `objeto_personal.creado` y `sesion_busqueda.recibida`, y limita
`objeto_en` a las consultas del diccionario.

### Qué no se guarda

Nombre, edad, grado de visión o cualquier dato de salud, ubicación, dirección IP, imágenes, audio,
transcripciones ni texto libre del entorno. De la persona solo hay email y hash de la contraseña, y
solo si decide crear una cuenta.

## Pruebas

Las pruebas crean una base de datos temporal en el PostgreSQL de `BD_URL`, aplican las migraciones
y la borran al acabar. Comprueban:

- que las migraciones crean exactamente lo que describen los modelos, y que se pueden deshacer;
- cada restricción (emails, hashes, rangos, valores cerrados, JSON de los eventos);
- que borrar una cuenta borra todo lo suyo y nada de las métricas;
- que no existe ninguna clave entre la cuenta y las métricas;
- que el rol del panel lee las vistas y no puede leer ni escribir nada más;
- la autenticación de principio a fin: alta, inicio de sesión, rotación y reutilización del
  refresco, cierre de sesión, borrado de la cuenta, 401 sin token válido (caducado, mal firmado,
  sin firma, de una cuenta borrada) y los límites de peticiones;
- la sincronización: valores de fábrica, guardado y lectura, aislamiento entre cuentas, alias
  repetidos, tope de objetos, textos y cuerpos no válidos, y borrado con la cuenta;
- las métricas: registro anónimo, lotes con sus eventos, reenvíos sin duplicados, rechazo de texto
  libre y de campos no previstos (ubicación, imagen, transcripción), valores en el borde de cada
  regla aceptados también por la base de datos, escenarios, límites y que ninguna de las dos
  credenciales sirve para las rutas de la otra;
- la supresión de las métricas: borra el dispositivo, sus búsquedas y sus eventos y nada de otras
  instalaciones ni de las cuentas, desaparece de las vistas del panel, el token deja de valer y
  no se puede pedir sin el token de dispositivo;
- los paneles: las vistas resumen bien lo enviado por la API y leen como nulo una clave que falta
  o tiene otro tipo; el usuario de Grafana lee las vistas y no puede leer tablas, escribir ni
  cambiar de rol; los datos de ejemplo se cargan y se borran sin tocar los reales; los JSON
  versionados son los que genera el código; y **cada consulta de cada panel se ejecuta con ese
  usuario** con la base de datos vacía, con datos, con filtros y con un filtro que no deja nada.
  Las cifras de tasa de éxito y mediana se recalculan a mano y se comparan. No se arranca Grafana:
  el aspecto de los paneles se revisa en el navegador.
