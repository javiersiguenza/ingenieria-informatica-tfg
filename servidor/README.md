# Servidor: plataforma de experimentación

Trabajo de Fin de Estudios del Grado en Ingeniería Informática de UNIR. Licencia AGPL-3.0-only.

Parte de servidor del TFG: cuentas (obligatorias para empezar a usar la app; después funciona sin
conexión), sincronización de preferencias y vocabulario personal, métricas seudónimas de las
búsquedas, paneles de Grafana y panel de administración propio.

Estado: completa y desplegada en un VPS detrás de Cloudflare, con despliegue automático desde la rama
principal (`despliegue/README.md`). La misma composición se levanta en un ordenador personal con una
orden («Composición completa», más abajo).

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
| `plataforma/usuario_api.py` | Crea el usuario de PostgreSQL de mínimos privilegios con el que se conecta la API (S10) |
| `plataforma/usuarios_bd.py` | Lo común a los dos: usuario con contraseña que hereda un rol de las migraciones |
| `plataforma/ejemplo.py` | Carga y borra datos de ejemplo (inventados) para ver los paneles |
| `grafana/provisioning/` | Fuente de datos y proveedor de paneles que Grafana carga al arrancar |
| `grafana/paneles/` | Los tres paneles en JSON (generados; no se editan a mano) |
| `tests/test_esquema.py` | 31 pruebas del esquema contra un PostgreSQL real |
| `tests/test_seguridad.py` | 19 pruebas de contraseñas, tokens y limitador (sin base de datos) |
| `tests/test_autenticacion.py` | 29 pruebas de la API de autenticación contra un PostgreSQL real |
| `tests/test_sincronizacion.py` | 35 pruebas de preferencias y vocabulario |
| `tests/test_metricas.py` | 67 pruebas de dispositivos, lotes de métricas, escenarios y supresión |
| `tests/test_paneles.py` | 124 pruebas de las vistas, el usuario de solo lectura, el ejemplo y cada consulta de cada panel |
| `tests/test_usuario_api.py` | 29 pruebas de lo que el usuario de la API no puede hacer (S10) |
| `tests/test_composicion.py` | 21 pruebas de la composición completa sin arrancarla (las resuelven Docker y Caddy) |
| `compose.yml` | **Composición completa**: Caddy (HTTPS), API, migraciones, PostgreSQL y Grafana |
| `Dockerfile`, `.dockerignore` | Imagen de la API y de las migraciones |
| `caddy/Caddyfile` | Proxy inverso: HTTPS, rutas, cabeceras de seguridad y tope del cuerpo |
| `comprobar_despliegue.py` | Comprueba desde fuera una plataforma en marcha (solo biblioteca estándar) |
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

## Composición completa (S05)

`compose.yml` levanta la plataforma entera con una orden (RNF-08). Solo necesita Docker; sirve
igual en el VPS (S06) y en el Mac, que es la alternativa gratuita para reproducir el trabajo.

```mermaid
flowchart LR
    I(["Internet"]) -->|"80 → redirige · 443 HTTPS"| C["caddy"]
    subgraph frontal["red frontal"]
        C -->|"/v1/*"| A["api (Uvicorn, 1 proceso)"]
        C -->|"/paneles/*"| G["grafana"]
    end
    subgraph datos["red datos"]
        M["migraciones (una vez por arranque)"] --> P[("postgres")]
        A -->|"api (S10)"| P
        G -->|"grafana_lector"| P
    end
```

| Servicio | Imagen | Qué hace |
|---|---|---|
| `caddy` | `caddy:2.11.9` (Apache-2.0) | Único con puertos publicados. Certificado automático, redirección de HTTP a HTTPS, cabeceras de seguridad, tope de 2 MB por petición a la API y 404 para todo lo que no sea `/v1/*` o `/paneles/*` |
| `migraciones` | la del `Dockerfile` | `alembic upgrade head`, `python -m plataforma.usuario_api` y `python -m plataforma.lector`; termina. La API y Grafana no arrancan si falla |
| `api` | la del `Dockerfile` (Python 3.13, usuario sin privilegios, sistema de ficheros de solo lectura) | Uvicorn con un único proceso, sin puerto publicado |
| `postgres` | `postgres:18-alpine` | Sin puerto publicado; datos en el volumen `datos_postgres` |
| `grafana` | `grafana/grafana:13.2.6` | Paneles en `https://DOMINIO/paneles/`, sin puerto publicado |

### En el Mac (sin dominio ni coste)

```bash
cd servidor
cp .env.ejemplo .env     # contraseñas aleatorias (openssl rand -hex 24), JWT_SECRETO y, para no
                         # chocar con otros programas: PUERTO_HTTP=8880, PUERTO_HTTPS=8443,
                         # URL_PUBLICA=https://plataforma.localhost:8443
docker compose --env-file .env up -d --build --wait
docker compose --env-file .env cp caddy:/data/caddy/pki/authorities/local/root.crt raiz.crt
python3 comprobar_despliegue.py https://plataforma.localhost:8443 --ip 127.0.0.1 \
    --ca raiz.crt --http 8880 --sin-puertos
```

Con un nombre acabado en `.localhost` Caddy firma el certificado con una autoridad propia que
crea en el primer arranque; `raiz.crt` es su certificado raíz (público, no se versiona). El
navegador avisará de que no conoce esa autoridad: es lo esperado en local.

### En el VPS (S06)

Bastionado, `.env`, despliegue desde el Mac y copias de seguridad: guía paso a paso en
[`despliegue/README.md`](despliegue/README.md). En el VPS el `.env` activa además
`compose.vps.yml` (IPv6 en la red de Caddy) con `COMPOSE_FILE`, así que las órdenes son las mismas.
`DOMINIO` lleva el nombre público, ya apuntando a la máquina, con los puertos 80 y 443 abiertos;
Caddy pide el certificado a Let's Encrypt en el primer arranque y lo renueva solo (volumen
`datos_caddy`).

Órdenes de uso:

```bash
docker compose --env-file .env run --rm migraciones python -m plataforma.escenarios crear "gafas sobre la mesa"
docker compose --env-file .env logs -f caddy          # registro de accesos (JSON)
docker compose --env-file .env up -d --build --wait   # actualizar tras un git pull
docker compose --env-file .env down                   # parar; los datos siguen en los volúmenes
```

`comprobar_despliegue.py` hace 27 comprobaciones desde fuera (24 con `--sin-puertos`, una más con
`--limites`): certificado válido, redirección a HTTPS, cabeceras, 404 fuera de `/v1/` y
`/paneles/`, documentación de la API no publicada, 401 sin token, 413 con un cuerpo de 3 MB
(también troceado), paneles con inicio de sesión, puertos internos cerrados y, con `--limites`,
que falsear `X-Forwarded-For` no esquiva el límite por IP.

### Decisiones de la composición

| Decisión | Motivo |
|---|---|
| Solo Caddy publica puertos; dos redes internas (`frontal` y `datos`) | Caddy no puede llegar a PostgreSQL y nada de dentro es alcanzable desde Internet |
| Migraciones como servicio de un solo uso del que dependen la API y Grafana | Una máquina limpia queda lista con una orden y la API nunca arranca con un esquema antiguo |
| La API se conecta con su propio usuario de PostgreSQL (S10), no con el propietario | Ver «Usuario de la API en PostgreSQL» |
| Un único proceso de Uvicorn | El límite de peticiones vive en memoria (S02); con varios procesos cada uno contaría por su lado |
| `--proxy-headers` fiándose de cualquier origen de la red interna | Caddy descarta el `X-Forwarded-For` que envía el cliente y pone la IP real; el puerto de la API no se publica |
| Registro de accesos solo en Caddy (Uvicorn con `--no-access-log`) | La API no duplica las IP: solo las registran Caddy y Grafana, y caducan antes de 30 días (S09) |
| Tope de 2 MB por petición en Caddy | Un lote normal ocupa unos 100 kB; corta los cuerpos enormes antes de que lleguen a la API |
| Errores de Caddy (404, 413, 502) con el formato `{"codigo", "mensaje"}` | La app trata igual todos los errores |
| Sin HTTP/3 y sin interfaz de administración de Caddy | Un puerto menos que abrir (443/udp) y nada que configurar en caliente |
| HSTS de un año sin `includeSubDomains` | El nombre será un subdominio; no debe afectar al resto del dominio |
| `/paneles/api/health` y `/paneles/metrics` no se publican | Revelan la versión y datos internos de Grafana sin iniciar sesión |
| Versiones fijas de todas las imágenes y dependencias de `uv.lock` | Reproducible; actualizar es un cambio revisado en el repositorio |
| Contenedores sin capacidades de más, `no-new-privileges`, API con usuario propio y solo lectura | Limita lo que puede hacer quien explote un fallo de la API |
| Registros de Docker con tope de 50 MB por servicio en local; en el VPS van a journald (S09) | El disco del VPS (40 GB) no se llena con registros |

### Limitaciones conocidas de la composición

- **Let's Encrypt no se ha probado todavía**: exige un nombre público y el VPS (S06). En local se
  ha probado todo lo demás con la autoridad propia de Caddy.
- Las migraciones siguen usando el usuario propietario, que en la imagen oficial de PostgreSQL es
  superusuario. Solo corre al arrancar y no recibe peticiones; separar propietario y superusuario
  no aporta casi nada con un único servicio que use la base de datos.
- Un lote de métricas que apure todos los límites a la vez (20 búsquedas con 500 eventos de 16
  claves) puede superar los 2 MB y recibir un 413: la app debe partir los lotes grandes (D12).
- En el Mac, Docker entrega todas las conexiones con la misma IP de origen, así que el límite por
  IP es común a todo lo que entra por el puerto publicado. En el VPS (Linux) llega la IP real;
  hay que comprobarlo allí con IPv4 e IPv6 (S06).
- El inicio de sesión de Grafana queda expuesto a Internet: lo protegen una contraseña aleatoria
  y el bloqueo de intentos del propio Grafana. No hay segundo factor.
- Copias de seguridad: ver `despliegue/` (S06). Los registros caducan por tiempo en el VPS (S09).
- Reiniciar la API pone a cero los contadores de los límites (viven en memoria).

### Usuario de la API en PostgreSQL (S10)

La API se conecta con el usuario `API_BD_USUARIO` (por defecto `api`), que crean las migraciones
con `python -m plataforma.usuario_api`. Hereda el rol `api_escritura` de la migración `0003`, que
concede a cada tabla solo lo que la API hace con ella:

| Tabla | Permisos |
|---|---|
| `cuenta` | `SELECT`, `INSERT`, `DELETE` y `UPDATE` solo de `hash_contrasena` (rehash con parámetros nuevos) |
| `token_refresco`, `objeto_personal` | `SELECT`, `INSERT`, `UPDATE`, `DELETE` |
| `preferencias` | `SELECT`, `INSERT`, `UPDATE` |
| `dispositivo` | `SELECT`, `INSERT`, `DELETE` |
| `sesion_busqueda` | `SELECT`, `INSERT` |
| `evento` | `INSERT` |
| `escenario` | `SELECT` (los crea el supervisor por consola) |

No es propietario de nada ni superusuario: no puede cambiar el esquema, vaciar tablas, crear
usuarios, leer las vistas de Grafana ni leer o ejecutar nada en el servidor (`COPY … PROGRAM`,
`pg_read_file`). Sus consultas se cortan a los 30 s, una transacción inactiva se cierra a los
60 s y admite 20 conexiones. Los borrados en cascada no necesitan `DELETE` en las tablas hijas:
PostgreSQL ejecuta las acciones de las claves ajenas como propietario.

Todas las pruebas de la API se conectan con un usuario creado así (fixture `motor_api`), de modo que
un permiso que falte se ve en las pruebas y no en el VPS; `tests/test_usuario_api.py` comprueba lo
que no puede hacer y que cada tabla tiene sus permisos decididos (una tabla nueva sin entrada en la
migración rompe esa prueba). En desarrollo (`uv run uvicorn …`) la API sigue usando `BD_URL`.

## API de autenticación (S02)

La cuenta es obligatoria para empezar a usar la app (RF-14); con la sesión iniciada, la app funciona
sin conexión.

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
- Detrás de Caddy, Uvicorn arranca con `--proxy-headers` para que el límite vea la IP real
  (hecho en S05, ver «Composición completa»).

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
  las claves que envía la app y leen los paneles están en «Datos de cada tipo de evento», y una
  prueba de contrato (`tests/test_contrato_app.py`) las mantiene de acuerdo.
- Cualquiera puede registrar instalaciones y enviar métricas inventadas; solo lo frenan los límites
  por IP y por instalación. Para la evaluación se filtra por los dispositivos propios.
- La API no limita el tamaño del cuerpo de la petición más allá del número de búsquedas y eventos:
  el tope en bytes (2 MB) lo pone Caddy (S05).
- Quien pierde el token (app desinstalada, llavero borrado) ya no puede suprimir sus métricas por
  la API: el servidor no tiene otra forma de saber cuáles son. Se borran todas al cerrar la
  evaluación (S09).
- Si la supresión coincide en el mismo instante con un lote en curso de la misma instalación, el
  lote puede responder 500 en vez de 401; en ningún caso queda nada guardado.

## Conservación de los datos (S09)

| Datos | Plazo | Cómo se cumple |
|---|---|---|
| Registros con la IP (Caddy, Grafana, SSH, cortafuegos) | Menos de 30 días | journald: un fichero por día y borrado diario de los que empiezan hace más de 28 (`despliegue/conservacion.sh`) |
| Sesiones de los paneles (IP del supervisor) | 14 días | `GF_AUTH_LOGIN_MAXIMUM_LIFETIME_DURATION` |
| Copias de seguridad | 14 días | `copia_seguridad.sh`; `conservacion.sh` avisa si queda alguna más antigua |
| Métricas | Hasta el cierre de la evaluación | `despliegue/purgar_metricas.sh` |
| Cuenta y lo que cuelga de ella | Hasta que se borra la cuenta | `DELETE /v1/cuentas/yo` (S02) |

Al cerrar la evaluación, `purgar_metricas.sh` pone `METRICAS_CERRADAS=1` (el registro de
instalaciones y los lotes responden 503 y la app deja lo pendiente en el teléfono; la supresión de
S08 sigue funcionando), guarda los resultados agregados por escenario, vacía las tablas con
`TRUNCATE` y sustituye las copias de seguridad por una sin métricas. Cubre también las
instalaciones que perdieron el token.

Limitaciones: los agregados de un solo participante no son anónimos en sentido estricto; las copias
automáticas de OVHcloud y las del Mac caducan o se borran aparte; el registro de PostgreSQL (WAL)
puede guardar restos hasta que se recicla; Cloudflare conserva sus propios registros; y los
inicios de sesión SSH de `wtmp` y `lastlog` (solo del administrador) no se caducan.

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
| **Administración de la plataforma** | Estado de la plataforma: cuentas, sesiones abiertas y en uso, altas e inicios de sesión por día, instalaciones, llegada de los lotes y su retraso, progreso de la evaluación frente a las 60 búsquedas de OE9, escenarios con su id y espacio en disco por tabla |

Los tres primeros se filtran por intervalo de tiempo (por defecto, 90 días), **Escenario**,
**Modelo** y **Versión**. Para la evaluación se elige el modelo del iPhone propio, lo que deja fuera los datos de
ejemplo (modelo `simulado`) y cualquier envío ajeno.

### Datos de cada tipo de evento

La API admite en `datos` cualquier clave con un número o un código. Estas son las que envía la app
(D12, `app/…/Sources/Datos/GrabadorDeSesion.swift`) y las que leen los paneles. Coinciden con la
propuesta de S04, así que no ha hecho falta otra migración; `tests/test_contrato_app.py` envía a la
API el lote que genera el código de la app (`tests/contrato/lote_de_la_app.json`) y comprueba que
cada vista lo lee. Si la app cambia una clave, se corrige la vista con otra migración.

| Tipo | Cuándo | Claves de `datos` |
|---|---|---|
| `latencia` | Una por etapa al terminar la búsqueda (resumen, no un dato por fotograma) | `etapa`, `n` (medidas), `media_ms`, `p50_ms`, `p95_ms`, `max_ms`. Etapas por fotograma analizado: `preparacion`, `detector` (solo el modelo), `filtros` (decodificar y filtrar), `fusion`, `arbitro` y `total` (de la captura del fotograma a que la decisión se entrega a la vibración, el sonido y la voz). Aparte: `obstaculos` (análisis LiDAR, 10 veces por segundo) y, una vez por búsqueda, `traduccion` y `codificador`. En `total`, `sucesos_descartados` si la búsqueda superó el tope de eventos |
| `deteccion` | Cada hito de la búsqueda | `hito`: `localizado` (primer fotograma en que el detector confirma el objeto, aunque un peligro tape la señal), `perdido`, `recuperado` (se vuelve a ver tras guiar con el ancla o perderlo), `alcance` (centrado y a menos de 0,3 m); `confianza` y `distancia_m` si hay detección |
| `aviso` | Cada cambio a un nivel de obstáculo que se comunica al usuario (no la superficie de apoyo del objeto en modo inspección) | `nivel` (`peligro`, `precaucion`, `desconocido`), `clase` (`mesa`, `pared`, `asiento`…, `pegado` si algo tapa la cámara, `ninguna` sin clasificar), `distancia_m` |
| `verificacion` | Filtro de tamaño con LiDAR (RF-16); la ruta lenta (`vlm`) llegará con D14 | `metodo` = `tamano`; `veredicto` = `rechazado`, uno por racha de fotogramas con candidatos descartados (se cierra tras 1 s sin descartes), con `fotogramas`, `candidatos` y `episodio_ms`; o `aceptado`, cuando un candidato de un objeto con rango de tamaño pasa el filtro y se confirma (como mucho uno por segundo sin verlo). Sin `duracion_ms`: el filtro no tiene coste propio medible |

Las vistas no extraen `fotogramas`, `candidatos`, `episodio_ms` ni `sucesos_descartados`: siguen en
`panel.eventos.datos` para el análisis de la evaluación (V04).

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

### Panel de administración (migración 0004)

Responde a «¿qué está pasando en la plataforma?» sin entrar por SSH. Lee seis vistas nuevas del
esquema `panel`, con el mismo usuario de solo lectura que los demás paneles:

| Vista | Una fila por | Qué da |
|---|---|---|
| `panel.cuentas` | cuenta | alta, sesiones abiertas, última actividad, si tiene preferencias, cuántos objetos personales |
| `panel.sesiones_de_cuenta` | inicio de sesión en un teléfono (familia de tokens de refresco) | inicio, última actividad (último refresco), caducidad, refrescos y estado: `abierta`, `cerrada` (cerró sesión o se revocó por reutilizar un refresco) o `caducada` |
| `panel.instalaciones` | instalación con el envío de métricas activado | modelo, versión, búsquedas (con escenario), eventos, última búsqueda y último envío |
| `panel.recepciones` | búsqueda recibida | cuándo llegó y cuánto tardó desde que terminó (cola de envío de la app) |
| `panel.escenarios` | escenario | id (el que se elige en la app), búsquedas, encontradas, primera y última |
| `panel.almacenamiento` | tabla | filas según las estadísticas de PostgreSQL y tamaño con índices; más el total de la base de datos |

**«Usuarios conectados».** El servidor no mantiene conexiones abiertas con la app: lo más parecido
es una sesión **abierta** (tiene un refresco válido) y **en uso ahora** (ha refrescado el acceso en
los últimos 15 minutos, que es lo que dura el token de acceso; la app lo renueva al usarla).

Decisiones:

- **Grafana y no una web de administración propia.** Grafana ya tiene inicio de sesión, está
  detrás de Caddy y sus paneles se generan desde `plataforma/paneles.py`. Una web propia en la API
  exigiría un rol de administrador, otro inicio de sesión y protección CSRF: más superficie de
  ataque para algo que solo consulta. Desde el panel **no se puede cambiar nada** (ni borrar cuentas
  ni cerrar sesiones): eso se sigue haciendo por consola en el VPS.
- **Sin datos personales.** Las vistas no tienen email, hashes ni el alias o la descripción de los
  objetos personales (solo cuántos hay). Una cuenta, una sesión o una instalación se identifican
  con los 8 primeros caracteres de su id. Para atender una petición sobre una cuenta concreta hay
  que consultar la base de datos en el VPS.
- **Cuentas y métricas siguen sin cruzarse** (AD-16): las vistas de cuentas no tienen columnas de
  métricas ni al revés, y las tablas siguen sin claves entre los dos grupos. Una prueba lo comprueba.
- **Sin variables de filtro.** Es el estado actual: el intervalo de tiempo solo afecta a las tres
  series por día.

### Limitaciones conocidas de los paneles

- **Aún no hay datos reales**: la app ya registra y envía (D12), pero el iPhone no alcanza la
  plataforma hasta que esté desplegada con HTTPS (S06). Los paneles se han comprobado con los datos
  de ejemplo, que son inventados y no deben usarse en la memoria, y con el lote de contrato de la app.
- Hasta D15 todas las búsquedas reales llegan con resultado `cancelado` (la app aún no sabe cuándo
  el usuario tiene el objeto): la tasa de éxito de los paneles no significa nada hasta entonces.
- Lo buscado solo se conoce si es del diccionario; el resto aparece como «(fuera del diccionario)».
- La composición de desarrollo publica Grafana por HTTP en `127.0.0.1`. En la completa (S05) se
  sirve con HTTPS bajo `/paneles/`; comprobado que Grafana antepone `/paneles` al enlace al
  detalle de una búsqueda (ruta absoluta `/d/…`).
- Quien entra en Grafana puede cambiar el valor de una variable en la URL y con ello el SQL que se
  ejecuta; por eso el usuario de la base de datos solo puede leer las vistas.
- Sin alertas: los paneles se consultan, no avisan.
- Administración: los intentos de inicio de sesión fallidos, los 429 del límite por IP y los
  errores de la API no se ven, porque no se guardan en la base de datos (el límite vive en memoria
  y los registros de acceso están en journald). Tampoco se ve si la recepción de métricas está
  cerrada (`METRICAS_CERRADAS`, variable de entorno de la API).
- «En uso ahora» es una aproximación: una sesión que refrescó hace 14 minutos y se cerró la app
  sigue contando hasta que pasan los 15.
- Las filas de «Almacenamiento» llegan con unos segundos de retraso (estadísticas de PostgreSQL).

## Panel de administración propio (A01–A04)

Aplicación aparte (`plataforma/admin/`, servicio `admin` de la composición, misma imagen) para
gestionar la plataforma, no solo consultarla. Diseño completo en `panel_admin.md` de la carpeta
de documentación. FastAPI con plantillas Jinja2 en el servidor, JavaScript propio mínimo (sin
CDN) y gráficos SVG generados en el servidor.

| Página | Qué permite |
|---|---|
| Inicio | Estado de los servicios (API, Grafana, Caddy, PostgreSQL), certificado, CPU, memoria, disco, copias de seguridad, alertas, búsquedas por día y abrir o cerrar la recepción de métricas en caliente |
| Evaluación | Progreso de V05 frente al objetivo, escenarios (crear, renombrar sin búsquedas, archivar), llegada de búsquedas en directo y exportación CSV por escenario |
| Búsquedas | Filtros, búsquedas sospechosas (duración o fps anómalos, sin eventos), detalle con línea de tiempo y apartar del análisis con un motivo cerrado (las vistas `panel.*` las excluyen) |
| Cuentas | Email enmascarado, sesiones, cerrar sesiones, bloquear, ver el email completo, exportar sus datos (RGPD art. 15 y 20) y borrar la cuenta |
| Instalaciones | Instalaciones de la app y borrado con sus métricas |
| Auditoría | Todo lo que se hace en el panel; la tabla solo admite inserciones (un disparador rechaza UPDATE, DELETE y TRUNCATE) |

### En directo

Las páginas se actualizan solas sin recargar (desde el 2026-12-04). El navegador
abre un canal de *Server-Sent Events* (`/f/vivo`, `plataforma/admin/vivo.py`) por el que el
servidor manda cada 2 s las cifras de la portada, CPU, memoria y disco, y lo nuevo desde el
último mensaje (búsquedas recibidas, altas de cuentas, instalaciones, inicios de sesión de la app
y acciones del panel, sin emails); el estado de los servicios, cada 10 s. En pantalla: indicador
«En directo», contadores que se animan al cambiar, gráficas de CPU y memoria de los últimos
3 minutos, lista de actividad y avisos emergentes. Sin bibliotecas: JavaScript propio, sin código
en línea (la CSP no cambia). Con «Reducir movimiento» del sistema no hay animaciones.

- El canal **no renueva la sesión**: una pestaña abierta no la mantiene viva sola. Solo se renueva
  con un `/f/latido` por minuto si el administrador ha tocado la página; al caducar, el canal
  avisa y la página vuelve a pedir la entrada.
- Cada conexión dura como mucho 15 min y el navegador abre otra; Caddy la pasa sin comprimir y
  sin retener (`flush_interval -1`), y el contenedor se apaga en 3 s aunque haya canales abiertos
  (`--timeout-graceful-shutdown`).
- Coste: una consulta ligera por pestaña abierta cada 2 s.

### Seguridad

- Dirección: `https://<dominio>/admin/` (en el VPS, https://tfg.javiersiguenza.com/admin/).
  Caddy lo publica como a Grafana, detrás de Cloudflare; el contenedor no publica puertos. El
  panel atiende con el prefijo `ADMIN_PREFIJO=/admin` y lo pone en enlaces y redirecciones.
  Caddy no le aplica su `Referrer-Policy: no-referrer` (el navegador mandaría `Origin: null` y el
  panel rechazaría los formularios); el panel pone `same-origin`. `comprobar_despliegue.py` lo
  comprueba en cada despliegue (inicio de sesión exigido, CSP, referente, origen ajeno → 403).
  *Cambio del 2026-12-03:* al principio solo se entraba por túnel SSH.
- Administradores en la tabla `administrador`, separada de las cuentas de la app. Contraseña con
  Argon2id y segundo factor TOTP obligatorio (RFC 6238, secreto cifrado con Fernet), 8 códigos de
  recuperación de un solo uso.
  Se entra en dos pasos: usuario y contraseña, y después el código en una página aparte
  (`/entrar/codigo`), donde Safari propone el código de la app Contraseñas. Entre los dos pasos
  solo hay una cookie firmada con HMAC que caduca a los 5 minutos; los fallos de contraseña y de
  código cuentan juntos para el bloqueo. Contrapartida: el primer paso revela si la contraseña
  es correcta (como en casi todos los servicios con segundo factor). Bloqueo de 15 min tras 5 fallos y 10 intentos por minuto por IP.
- Sesión en cookie `__Host-` (Secure, HttpOnly, SameSite=Strict); el servidor guarda su SHA-256;
  caduca a los 30 min sin actividad y a las 8 h.
- CSRF con token HMAC y comprobación del origen; CSP sin código en línea; solo `localhost`.
- Acciones críticas: motivo, código TOTP y, para borrar, teclear los 8 primeros caracteres del
  identificador. Tras entrar o dar un código, esa sesión no vuelve a pedirlo durante 15 minutos
  (como el «modo sudo» de GitHub; columna `sesion_admin.verificada_hasta`, migración 0006): un
  código no se puede reutilizar, y sin la ventana dos acciones seguidas obligaban a esperar al
  siguiente (cambio del 2026-12-03). Cinco códigos fallidos cierran todas las sesiones del administrador.
- Usuario de PostgreSQL propio (`panel_admin`, rol `admin_gestion`, migración 0005) con permisos
  por tabla y columna: puede leer la auditoría e insertar en ella, nunca modificarla.

### Crear el primer administrador (en el VPS)

```bash
cd ~/plataforma
docker compose -f compose.yml -f compose.vps.yml --env-file .env run --rm migraciones python -m plataforma.admin.consola crear <usuario>
```

Pide la contraseña, muestra el secreto TOTP (y su URI `otpauth://`) para la aplicación de
autenticación y los códigos de recuperación, que solo se muestran una vez. Otras órdenes de
`plataforma.admin.consola`: `factor` (nuevo segundo factor), `clave`, `desbloquear`, `activar`,
`desactivar` y `listar`.

### Limitaciones conocidas del panel

- Los registros se consultan, no se exportan, y Loki solo existe con datos en el VPS (ver
  «Registros, seguridad y configuración remota»).
- En macOS no hay `/proc`: CPU y memoria salen como «—» en local.
- La caducidad del certificado se lee conectando a Caddy; si Caddy no responde, se muestra «—».
- Un único administrador previsto; no hay roles distintos entre administradores.
- Publicado en internet: lo protegen la contraseña, el segundo factor, los límites de intentos y
  Cloudflare. Quien conozca el usuario puede provocar el bloqueo de 15 min con 5 fallos (se
  deshace con `consola desbloquear`).

## Operaciones (A07)

Página `/admin/operaciones` (`plataforma/admin/operaciones.py`). El panel sigue sin poder ejecutar
nada en la máquina: no tiene el socket de Docker ni el usuario propietario de la base de datos.
Lee lo que apuntan los scripts del servidor y, para lo único que pide, deja un fichero vacío.

- **Copias de seguridad:** lista de las copias guardadas con su origen (nocturna, antes de un
  despliegue, pedida desde el panel, a mano) y el resultado de su restauración de prueba.
  `copia_seguridad.sh` restaura cada copia en una base de datos de usar y tirar
  (`comprobacion_copia`), comprueba que tiene las mismas tablas que la real, la borra y apunta
  una línea en `/var/lib/plataforma/estado/copias.jsonl`. Si la restauración de prueba falla, la
  copia se conserva y la línea lo dice. Las copias no se descargan desde el panel.
- **Hacer una copia ahora:** el panel crea `/var/lib/plataforma/peticiones/copia` (vacío) y
  `plataforma-copia-pedida.path` lanza la misma `copia_seguridad.sh` al verlo. La petición se
  audita (`copia_pedir`, migración 0008). Como mucho una copia cada cinco minutos, comprobado en
  el panel y otra vez en la unidad de systemd.
- **Despliegues:** `recibir_despliegue.sh` apunta en `despliegues.jsonl` la versión, la anterior,
  las horas y el resultado (`ok`, `revertido` si volvió a la versión anterior, `fallo`). Una
  llamada rechazada (versión no válida, paquete que no es) no se apunta.
- **Recepción de métricas:** el mismo interruptor en caliente de Inicio.
- **Simulación de la purga:** cuenta lo que borraría `purgar_metricas.sh` (instalaciones,
  búsquedas, eventos y copias que se sustituirían), lo que se conservaría y los resultados
  agregados que quedarían, y avisa de lo pendiente (búsquedas sospechosas sin revisar, evaluación
  sin completar). Solo lee: el usuario `panel_admin` no puede vaciar esas tablas. La purga de
  verdad sigue siendo por consola.

Inicio avisa si la última copia falló o no superó la restauración de prueba, si el último
despliegue falló y si una copia pedida lleva más de tres minutos sin atender.

Las dos carpetas y las unidades las crea, una vez, `sudo bash despliegue/instalar_operaciones.sh`
(antes de desplegar la versión que monta las carpetas). En el VPS el panel monta `estado` en solo
lectura y `peticiones` en escritura; en local no hay ninguna de las dos y la página lo dice.

Limitaciones: los historiales guardan las últimas 200 líneas y empiezan el día en que se instaló
(las copias anteriores salen «sin datos»); la restauración de prueba comprueba que la copia se
restaura entera y el número de tablas, no compara los datos fila a fila; quien tome el control del
panel puede pedir copias (una cada cinco minutos), nada más; la simulación no incluye las latencias
por etapa que sí guarda el fichero de agregados de la purga.

## Registros, seguridad y configuración remota (A05, A06, A08)

### Registro estructurado

La API y el panel escriben una línea JSON por petición (`plataforma/registro.py`): fecha, nivel,
servicio, identificador de la petición, método, ruta **como plantilla** (`/v1/cuentas/yo/vocabulario/{id}`,
nunca la dirección con sus valores), estado, milisegundos e IP. A esa línea se añade el código del
error cuando lo hay y un `suceso` en tres casos: `inicio_fallido`, `cuenta_limitada` y
`refresco_reutilizado`. Nunca se escribe el cuerpo de la petición, una cabecera, un token ni un
email: en los inicios fallidos la cuenta aparece como `email_hash`, los 16 primeros caracteres de un
HMAC-SHA256 del email con el secreto de la API, que permite ver que alguien insiste contra la
misma cuenta sin saber cuál es. Las comprobaciones de salud y los ficheros estáticos correctos no
se registran.

Caddy pone el identificador de la petición (`X-Request-ID`) y lo anota en su propio registro de
accesos, de modo que la línea de Caddy y la de la API de una misma petición se encuentran con el
mismo identificador.

### Loki y Alloy

| Servicio | Imagen | Qué hace |
|----------|--------|----------|
| `loki` | `grafana/loki:3.7.11` (AGPL-3.0, sin modificar) | Guarda los registros 28 días (672 h) en un volumen; un solo proceso, sin puertos publicados, en una red a la que solo llegan el panel y el recolector |
| `alloy` | `grafana/alloy:v1.22.0` (Apache-2.0, sin modificar) | Solo en el VPS (`compose.vps.yml`): lee journald y envía a Loki las líneas de los contenedores `tfg-plataforma-*`, con la etiqueta `servicio`; el resto del diario del sistema no sale de journald |

Los dos arrancan con el envío de estadísticas a Grafana Labs desactivado. El plazo de Loki es el
mismo que el de journald (S09), porque las líneas llevan direcciones IP. En el Mac los contenedores
no registran en journald, así que Loki arranca vacío y las páginas del panel lo dicen.

### Páginas del panel

- **Registros** (`/admin/registros`): filtro por servicio, nivel, intervalo y texto, cinco consultas
  guardadas, seguimiento en vivo y enlace por identificador de petición. Como mucho 300 líneas por
  consulta. No hay exportación.
- **Seguridad y errores** (`/admin/seguridad`): peticiones, 4xx, 5xx y latencias de la API,
  errores por ruta, peticiones limitadas (429) por ruta e IP, inicios fallidos por IP y por
  resumen de email, cuentas limitadas, refrescos reutilizados, lo que rechaza Caddy y los accesos
  al propio panel (estos últimos salen de la auditoría, no de Loki).
- **Configuración de la app** (`/admin/configuracion`): los tres valores de la configuración
  remota. Guardar exige motivo y verificación reciente, y queda en la auditoría
  (`configuracion_app`).

### Configuración remota de la app

`GET /v1/configuracion` es pública, no lleva credenciales y está limitada a 60 peticiones por
minuto e IP. Devuelve:

| Campo | Significado |
|-------|-------------|
| `mantenimiento` | Texto que la app muestra y lee una vez al abrirse, o `null` |
| `version_minima` | Versión por debajo de la cual la app recomienda actualizarse, o `null` |
| `comprobacion_por_defecto` | Valor inicial de la comprobación con el modelo de visión, mientras no se haya cambiado en Ajustes |

Los valores viven en la tabla `configuracion` (migración 0007: claves `app_mantenimiento`,
`app_version_minima` y `app_comprobacion_vlm`). La app guarda lo último recibido y sigue con ello
sin conexión; nada de esto impide buscar.

### Limitaciones conocidas

- El recolector solo se ha podido probar en el VPS: en el Mac no hay journald.
- Los registros de antes de arrancar Alloy solo se recuperan de las últimas 12 horas; lo anterior
  sigue en journald.
- Loki guarda otra copia, en el mismo disco, de líneas con IP que ya estaban en journald. El plazo
  es el mismo, pero la purga de Loki la hace su compactador cada cierto tiempo, no al minuto.
- El resumen del email es un seudónimo, no un dato anónimo: quien tenga el secreto de la API y un
  email puede comprobar si coincide.
- Un aviso de mantenimiento solo llega a quien abre la app con conexión.
- La versión mínima solo recomienda: sin tienda de aplicaciones no hay forma de actualizar desde
  la app.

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
- la composición completa, sin arrancarla: Docker resuelve `compose.yml` y se comprueba que solo
  Caddy publica puertos, que Caddy no comparte red con PostgreSQL, que todas las imágenes llevan
  versión fija, el orden de arranque (PostgreSQL → migraciones → API y Grafana → Caddy), que la
  API no recibe las credenciales de Grafana, que no arranca si falta una variable obligatoria,
  que `.env.ejemplo` las declara todas, que Uvicorn usa un único proceso detrás del proxy y que
  Caddy acepta su configuración (tope del cuerpo, sin administración, sin HTTP/3). Se omiten sin
  Docker. La plataforma en marcha se comprueba con `comprobar_despliegue.py`.
