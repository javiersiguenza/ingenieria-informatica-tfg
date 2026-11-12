# Servidor: plataforma de experimentación

Trabajo de Fin de Estudios del Grado en Ingeniería Informática de UNIR. Licencia AGPL-3.0-only.

Parte de servidor del TFG: cuenta opcional (preferencias y vocabulario personal) y métricas
seudónimas de las búsquedas para los paneles de la evaluación. La app funciona entera sin él.

Estado: **modelo de datos y migraciones (S01)**. La API (S02, S03), los paneles de Grafana (S04) y
la composición completa con HTTPS (S05) se añaden en las tareas siguientes.

## Contenido

| Ruta | Qué es |
|---|---|
| `plataforma/modelos.py` | Modelos SQLAlchemy 2: descripción del esquema que usará la API |
| `migraciones/versions/` | Migraciones de Alembic, escritas a mano; son las que crean el esquema |
| `tests/test_esquema.py` | 31 pruebas contra un PostgreSQL real |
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
```

Otras órdenes: `uv run alembic check` (¿los modelos y las migraciones coinciden?),
`uv run alembic downgrade base` (deshace todo), `uv run alembic upgrade head --sql` (muestra el SQL
sin ejecutarlo), `uv run ruff check . && uv run ruff format .` (estilo).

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
- que el rol del panel lee las vistas y no puede leer ni escribir nada más.
