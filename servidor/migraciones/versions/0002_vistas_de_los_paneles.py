# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Vistas que leen los paneles de Grafana (S04, RF-11): una por tipo de evento y un resumen por
búsqueda.

Revisión: 0002
Anterior: 0001

El campo «datos» de un evento es un JSON sin esquema por tipo. Estas vistas son el único sitio
que conoce sus claves (las documenta servidor/README.md, «Datos de cada tipo de evento»): los
paneles consultan columnas con nombre y tipo, y si la app cambia una clave (D12) se corrige la
vista con otra migración, no cada panel.

Una clave que falta o que llega con otro tipo se lee como NULL: un evento raro deja un hueco en
el panel, nunca un error de conversión que lo deje en blanco.
"""

from alembic import op

revision = "0002"
down_revision = "0001"
branch_labels = None
depends_on = None

ROL_PANEL = "panel_lectura"

FUNCION_NUMERO = """
CREATE FUNCTION panel.numero(valor jsonb) RETURNS double precision
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT CASE WHEN jsonb_typeof(valor) = 'number' THEN (valor #>> '{}')::double precision END
$$
"""

FUNCION_CODIGO = """
CREATE FUNCTION panel.codigo(valor jsonb) RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT CASE WHEN jsonb_typeof(valor) = 'string' THEN valor #>> '{}' END
$$
"""

# Una fila por búsqueda con lo que los paneles filtran (escenario, modelo, versión) y lo que se
# resume de sus eventos. Las búsquedas sin escenario se agrupan bajo «(sin escenario)».
VISTA_BUSQUEDAS = """
CREATE VIEW panel.busquedas AS
SELECT s.id, s.dispositivo_id, d.modelo, d.version_app,
       coalesce(e.nombre, '(sin escenario)') AS escenario,
       s.objeto_en, s.origen_vector, s.resultado, s.duracion_ms, s.fps_medio, s.inicio,
       r.localizado_ms,
       coalesce(r.avisos, 0) AS avisos,
       coalesce(r.avisos_peligro, 0) AS avisos_peligro,
       coalesce(r.perdidas, 0) AS perdidas
FROM sesion_busqueda s
JOIN dispositivo d ON d.id = s.dispositivo_id
LEFT JOIN escenario e ON e.id = s.escenario_id
LEFT JOIN LATERAL (
    SELECT min(ev.t_ms) FILTER (
               WHERE ev.tipo = 'deteccion' AND panel.codigo(ev.datos -> 'hito') = 'localizado'
           ) AS localizado_ms,
           count(*) FILTER (WHERE ev.tipo = 'aviso') AS avisos,
           count(*) FILTER (
               WHERE ev.tipo = 'aviso' AND panel.codigo(ev.datos -> 'nivel') = 'peligro'
           ) AS avisos_peligro,
           count(*) FILTER (
               WHERE ev.tipo = 'deteccion' AND panel.codigo(ev.datos -> 'hito') = 'perdido'
           ) AS perdidas
    FROM evento ev
    WHERE ev.sesion_id = s.id
) r ON true
"""

# Columnas comunes de las vistas por tipo de evento: las mismas por las que filtran los paneles.
_CONTEXTO = """ev.id, ev.sesion_id, s.inicio,
       s.inicio + make_interval(secs => ev.t_ms / 1000.0) AS momento, ev.t_ms,
       d.modelo, d.version_app, coalesce(e.nombre, '(sin escenario)') AS escenario"""

_ORIGEN = """FROM evento ev
JOIN sesion_busqueda s ON s.id = ev.sesion_id
JOIN dispositivo d ON d.id = s.dispositivo_id
LEFT JOIN escenario e ON e.id = s.escenario_id"""

# nombre de la vista → (tipo de evento, columnas que se extraen de «datos»)
VISTAS_DE_EVENTOS = {
    "latencias": (
        "latencia",
        """panel.codigo(ev.datos -> 'etapa') AS etapa,
       panel.numero(ev.datos -> 'n') AS fotogramas,
       panel.numero(ev.datos -> 'media_ms') AS media_ms,
       panel.numero(ev.datos -> 'p50_ms') AS p50_ms,
       panel.numero(ev.datos -> 'p95_ms') AS p95_ms,
       panel.numero(ev.datos -> 'max_ms') AS max_ms""",
    ),
    "detecciones": (
        "deteccion",
        """panel.codigo(ev.datos -> 'hito') AS hito,
       panel.numero(ev.datos -> 'confianza') AS confianza,
       panel.numero(ev.datos -> 'distancia_m') AS distancia_m""",
    ),
    "avisos": (
        "aviso",
        """panel.codigo(ev.datos -> 'nivel') AS nivel,
       panel.codigo(ev.datos -> 'clase') AS clase,
       panel.numero(ev.datos -> 'distancia_m') AS distancia_m""",
    ),
    "verificaciones": (
        "verificacion",
        """panel.codigo(ev.datos -> 'metodo') AS metodo,
       panel.codigo(ev.datos -> 'veredicto') AS veredicto,
       panel.numero(ev.datos -> 'duracion_ms') AS duracion_ms""",
    ),
}


def upgrade() -> None:
    op.execute(FUNCION_NUMERO)
    op.execute(FUNCION_CODIGO)
    op.execute(VISTA_BUSQUEDAS)
    for vista, (tipo, columnas) in VISTAS_DE_EVENTOS.items():
        op.execute(
            f"CREATE VIEW panel.{vista} AS\nSELECT {_CONTEXTO},\n       {columnas}\n"
            f"{_ORIGEN}\nWHERE ev.tipo = '{tipo}'"
        )
    # El GRANT de 0001 solo alcanzó a las vistas que existían entonces.
    op.execute(f"GRANT SELECT ON ALL TABLES IN SCHEMA panel TO {ROL_PANEL}")


def downgrade() -> None:
    for vista in VISTAS_DE_EVENTOS:
        op.execute(f"DROP VIEW panel.{vista}")
    op.execute("DROP VIEW panel.busquedas")
    op.execute("DROP FUNCTION panel.codigo(jsonb)")
    op.execute("DROP FUNCTION panel.numero(jsonb)")
