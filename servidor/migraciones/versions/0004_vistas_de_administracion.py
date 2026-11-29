# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Vistas del panel de administración de la plataforma (Grafana, «Administración»).

Revisión: 0004
Anterior: 0003

Dan al supervisor el estado de la plataforma sin darle a Grafana acceso a datos personales:

- panel.cuentas, panel.sesiones_de_cuenta: cuántas cuentas hay, cuándo se crearon, qué sesiones
  siguen abiertas y cuándo se usaron por última vez. **Sin email, sin hashes y sin el texto de
  los objetos personales** (solo cuántos tiene cada cuenta): la cuenta se identifica con los
  8 primeros caracteres de su id, que no dicen nada fuera de la base de datos.
- panel.instalaciones, panel.recepciones: instalaciones de la app y llegada de los lotes.
- panel.escenarios: escenarios de la evaluación con sus búsquedas (V05).
- panel.almacenamiento: filas y tamaño de cada tabla (vigilar el disco del VPS y la purga, S09).

Las vistas de cuentas y las de métricas no comparten ninguna columna que permita cruzarlas
(AD-16): no hay clave entre los dos grupos de tablas y ninguna vista mezcla los dos.

«Última actividad» de una sesión = el último refresco: la app pide un token de acceso nuevo
cada 15 minutos de uso (S02), así que una sesión refrescada hace menos de 15 minutos está en uso.
"""

from alembic import op

revision = "0004"
down_revision = "0003"
branch_labels = None
depends_on = None

ROL_PANEL = "panel_lectura"

# Una fila por familia de tokens de refresco = un inicio de sesión en un teléfono.
VISTA_SESIONES_DE_CUENTA = """
CREATE VIEW panel.sesiones_de_cuenta AS
SELECT left(t.familia_id::text, 8) AS sesion,
       left(t.cuenta_id::text, 8) AS cuenta,
       min(t.creado) AS inicio,
       max(t.creado) AS ultima_actividad,
       max(t.caduca) AS caduca,
       count(*) - 1 AS refrescos,
       CASE
           WHEN bool_or(t.revocado IS NULL AND t.caduca > now()) THEN 'abierta'
           WHEN max(t.caduca) <= now() THEN 'caducada'
           ELSE 'cerrada'
       END AS estado
FROM token_refresco t
GROUP BY t.familia_id, t.cuenta_id
"""

VISTA_CUENTAS = """
CREATE VIEW panel.cuentas AS
SELECT left(c.id::text, 8) AS cuenta,
       c.creada,
       (p.cuenta_id IS NOT NULL) AS con_preferencias,
       (SELECT count(*) FROM objeto_personal o WHERE o.cuenta_id = c.id) AS objetos_personales,
       (SELECT count(DISTINCT t.familia_id) FROM token_refresco t
        WHERE t.cuenta_id = c.id AND t.revocado IS NULL AND t.caduca > now())
           AS sesiones_abiertas,
       (SELECT max(t.creado) FROM token_refresco t WHERE t.cuenta_id = c.id) AS ultima_actividad
FROM cuenta c
LEFT JOIN preferencias p ON p.cuenta_id = c.id
"""

VISTA_INSTALACIONES = """
CREATE VIEW panel.instalaciones AS
SELECT left(d.id::text, 8) AS instalacion,
       d.modelo, d.version_app, d.registrado,
       count(s.id) AS busquedas,
       count(s.escenario_id) AS busquedas_con_escenario,
       max(s.inicio) AS ultima_busqueda,
       max(s.recibida) AS ultima_recepcion,
       coalesce(sum(ev.eventos), 0)::bigint AS eventos
FROM dispositivo d
LEFT JOIN sesion_busqueda s ON s.dispositivo_id = d.id
LEFT JOIN LATERAL (SELECT count(*) AS eventos FROM evento e WHERE e.sesion_id = s.id) ev ON true
GROUP BY d.id
"""

# Una fila por búsqueda recibida, con lo que tardó en llegar desde el teléfono (cola de envío).
VISTA_RECEPCIONES = """
CREATE VIEW panel.recepciones AS
SELECT s.id, left(s.dispositivo_id::text, 8) AS instalacion, d.modelo, d.version_app,
       coalesce(e.nombre, '(sin escenario)') AS escenario,
       s.resultado, s.inicio, s.recibida,
       extract(epoch FROM s.recibida - (s.inicio + make_interval(secs => s.duracion_ms / 1000.0)))
           AS retraso_s,
       (SELECT count(*) FROM evento ev WHERE ev.sesion_id = s.id) AS eventos
FROM sesion_busqueda s
JOIN dispositivo d ON d.id = s.dispositivo_id
LEFT JOIN escenario e ON e.id = s.escenario_id
"""

VISTA_ESCENARIOS = """
CREATE VIEW panel.escenarios AS
SELECT e.id, e.nombre,
       count(s.id) AS busquedas,
       count(s.id) FILTER (WHERE s.resultado = 'encontrado') AS encontradas,
       min(s.inicio) AS primera,
       max(s.inicio) AS ultima
FROM escenario e
LEFT JOIN sesion_busqueda s ON s.escenario_id = e.id
GROUP BY e.id
"""

# Filas vivas según las estadísticas de PostgreSQL (sin recorrer las tablas; se actualizan con
# unos segundos de retraso) y tamaño en disco con índices y TOAST.
VISTA_ALMACENAMIENTO = """
CREATE VIEW panel.almacenamiento AS
SELECT t.relname::text AS tabla,
       t.n_live_tup AS filas,
       pg_total_relation_size(t.relid) AS bytes
FROM pg_stat_user_tables t
WHERE t.schemaname = 'public' AND t.relname <> 'alembic_version'
UNION ALL
SELECT '(base de datos completa)', NULL, pg_database_size(current_database())
"""

VISTAS = {
    "sesiones_de_cuenta": VISTA_SESIONES_DE_CUENTA,
    "cuentas": VISTA_CUENTAS,
    "instalaciones": VISTA_INSTALACIONES,
    "recepciones": VISTA_RECEPCIONES,
    "escenarios": VISTA_ESCENARIOS,
    "almacenamiento": VISTA_ALMACENAMIENTO,
}


def upgrade() -> None:
    for sql in VISTAS.values():
        op.execute(sql)
    op.execute(f"GRANT SELECT ON ALL TABLES IN SCHEMA panel TO {ROL_PANEL}")


def downgrade() -> None:
    for vista in reversed(VISTAS):
        op.execute(f"DROP VIEW panel.{vista}")
