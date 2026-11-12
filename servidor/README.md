# Servidor: plataforma de experimentación

Trabajo de Fin de Estudios del Grado en Ingeniería Informática de UNIR. Licencia AGPL-3.0-only.

Parte de servidor del TFG: cuenta opcional (preferencias y vocabulario personal) y métricas
seudónimas de las búsquedas para los paneles de la evaluación. La app funciona entera sin él.

Estado: **modelo de datos y migraciones (S01) y API de autenticación (S02)**. La API de métricas y
de preferencias (S03), los paneles de Grafana (S04) y la composición completa con HTTPS (S05) se
añaden en las tareas siguientes.

## Contenido

| Ruta | Qué es |
|---|---|
| `plataforma/modelos.py` | Modelos SQLAlchemy 2: descripción del esquema que usará la API |
| `migraciones/versions/` | Migraciones de Alembic, escritas a mano; son las que crean el esquema |
| `plataforma/api.py` | Aplicación FastAPI (`crear_app`) y `GET /v1/salud` |
| `plataforma/autenticacion.py` | Rutas de la cuenta: alta, inicio y cierre de sesión, refresco y borrado |
| `plataforma/seguridad.py` | Argon2id, JWT de acceso y token de refresco, sin base de datos ni HTTP |
| `plataforma/limitador.py` | Límite de peticiones en memoria (ventana deslizante) |
| `plataforma/errores.py` | Formato único de los errores: `{"codigo", "mensaje"}` |
| `tests/test_esquema.py` | 31 pruebas del esquema contra un PostgreSQL real |
| `tests/test_seguridad.py` | 19 pruebas de contraseñas, tokens y limitador (sin base de datos) |
| `tests/test_autenticacion.py` | 29 pruebas de la API contra un PostgreSQL real |
| `compose.desarrollo.yml` | PostgreSQL 18 para desarrollar en el Mac (solo escucha en 127.0.0.1) |
| `.env.ejemplo` | Variables de entorno; se copia a `.env`, que no se versiona |

## Uso en local

Requisitos: Docker y [uv](https://docs.astral.sh/uv/). Todo es gratuito y de código abierto.

```bash
cd servidor
cp .env.ejemplo .env                      # y cambiar la contraseña
uv sync                                   # entorno con las dependencias
docker compose -f compose.desarrollo.yml --env-file .env up -d --wait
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
  sin firma, de una cuenta borrada) y los límites de peticiones.
