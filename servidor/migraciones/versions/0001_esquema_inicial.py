# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Esquema inicial: cuenta opcional, métricas seudónimas y vistas de solo lectura para Grafana.

Revisión: 0001
Anterior: —

Escrita a mano (no autogenerada) para que cada restricción sea explícita. La prueba
tests/test_esquema.py::test_modelos_y_migraciones_coinciden vigila que no se separe de
plataforma/modelos.py.

op.f() marca los nombres de los CHECK como definitivos: sin él, Alembic les volvería a aplicar la
convención de nombres de los modelos (ck_<tabla>_ck_<tabla>_…).
"""

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql as pg

revision = "0001"
down_revision = None
branch_labels = None
depends_on = None

UUID = pg.UUID(as_uuid=True)
TS = pg.TIMESTAMP(timezone=True)
UUID_ALEATORIO = sa.text("gen_random_uuid()")
AHORA = sa.text("now()")

# Rol sin inicio de sesión que solo puede leer las vistas del esquema «panel». El usuario con el
# que se conecta Grafana (se crea en el despliegue, S05) lo hereda: nunca ve emails ni tokens.
ROL_PANEL = "panel_lectura"

# «datos» de un evento: objeto JSON plano, hasta 16 claves, valores numéricos, booleanos o códigos
# cortos en minúsculas. Impide guardar texto libre (RF-10, RNF-12) aunque fallase la API.
FUNCION_DATOS = """
CREATE FUNCTION datos_de_evento_validos(d jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT CASE
        WHEN jsonb_typeof(d) <> 'object' THEN false
        ELSE (SELECT count(*) FROM jsonb_object_keys(d)) <= 16
            AND NOT EXISTS (
                SELECT 1 FROM jsonb_each(d) AS e(clave, valor)
                WHERE e.clave !~ '^[a-z][a-z0-9_]{0,31}$'
                   OR NOT (
                        jsonb_typeof(e.valor) IN ('number', 'boolean')
                        OR (jsonb_typeof(e.valor) = 'string'
                            AND (e.valor #>> '{}') ~ '^[a-z0-9_]{1,32}$')
                   )
            )
    END
$$
"""

VISTA_SESIONES = """
CREATE VIEW panel.sesiones AS
SELECT s.id, s.dispositivo_id, d.modelo, d.version_app, e.nombre AS escenario,
       s.objeto_en, s.origen_vector, s.resultado, s.duracion_ms, s.fps_medio, s.inicio
FROM sesion_busqueda s
JOIN dispositivo d ON d.id = s.dispositivo_id
LEFT JOIN escenario e ON e.id = s.escenario_id
"""

VISTA_EVENTOS = """
CREATE VIEW panel.eventos AS
SELECT ev.id, ev.sesion_id, ev.tipo, ev.t_ms, ev.datos,
       s.inicio + make_interval(secs => ev.t_ms / 1000.0) AS momento,
       s.dispositivo_id, s.escenario_id
FROM evento ev
JOIN sesion_busqueda s ON s.id = ev.sesion_id
"""


def upgrade() -> None:
    # ---------------------------------------------------------------- cuenta (opcional)
    op.create_table(
        "cuenta",
        sa.Column("id", UUID, server_default=UUID_ALEATORIO, nullable=False),
        sa.Column("email", sa.Text, nullable=False),
        sa.Column("hash_contrasena", sa.Text, nullable=False),
        sa.Column("creada", TS, server_default=AHORA, nullable=False),
        sa.PrimaryKeyConstraint("id", name="pk_cuenta"),
        sa.UniqueConstraint("email", name="uq_cuenta_email"),
        sa.CheckConstraint(
            "email = lower(email) AND char_length(email) <= 254 AND email ~ '^[^@ ]+@[^@ ]+$'",
            name=op.f("ck_cuenta_email_normalizado"),
        ),
        sa.CheckConstraint(
            "left(hash_contrasena, 10) = '$argon2id$'", name=op.f("ck_cuenta_hash_argon2id")
        ),
    )

    op.create_table(
        "token_refresco",
        sa.Column("id", UUID, server_default=UUID_ALEATORIO, nullable=False),
        sa.Column("cuenta_id", UUID, nullable=False),
        sa.Column("familia_id", UUID, nullable=False),
        sa.Column("hash_token", sa.Text, nullable=False),
        sa.Column("creado", TS, server_default=AHORA, nullable=False),
        sa.Column("caduca", TS, nullable=False),
        sa.Column("revocado", TS, nullable=True),
        sa.PrimaryKeyConstraint("id", name="pk_token_refresco"),
        sa.ForeignKeyConstraint(
            ["cuenta_id"], ["cuenta.id"], name="fk_token_refresco_cuenta_id", ondelete="CASCADE"
        ),
        sa.UniqueConstraint("hash_token", name="uq_token_refresco_hash_token"),
        sa.CheckConstraint(
            "hash_token ~ '^[0-9a-f]{64}$'", name=op.f("ck_token_refresco_hash_sha256")
        ),
        sa.CheckConstraint("caduca > creado", name=op.f("ck_token_refresco_caducidad_posterior")),
    )
    op.create_index("ix_token_refresco_cuenta_id", "token_refresco", ["cuenta_id"])
    op.create_index("ix_token_refresco_familia_id", "token_refresco", ["familia_id"])
    op.create_index("ix_token_refresco_caduca", "token_refresco", ["caduca"])

    op.create_table(
        "preferencias",
        sa.Column("cuenta_id", UUID, nullable=False),
        sa.Column("velocidad_voz", sa.REAL, server_default=sa.text("0.5"), nullable=False),
        sa.Column("intensidad_haptica", sa.REAL, server_default=sa.text("1.0"), nullable=False),
        sa.Column("guia_sonora", sa.Boolean, server_default=sa.text("true"), nullable=False),
        sa.Column("actualizada", TS, server_default=AHORA, nullable=False),
        sa.PrimaryKeyConstraint("cuenta_id", name="pk_preferencias"),
        sa.ForeignKeyConstraint(
            ["cuenta_id"], ["cuenta.id"], name="fk_preferencias_cuenta_id", ondelete="CASCADE"
        ),
        sa.CheckConstraint(
            "velocidad_voz BETWEEN 0 AND 1", name=op.f("ck_preferencias_velocidad_voz_rango")
        ),
        sa.CheckConstraint(
            "intensidad_haptica BETWEEN 0 AND 1",
            name=op.f("ck_preferencias_intensidad_haptica_rango"),
        ),
    )

    op.create_table(
        "objeto_personal",
        sa.Column("id", UUID, server_default=UUID_ALEATORIO, nullable=False),
        sa.Column("cuenta_id", UUID, nullable=False),
        sa.Column("alias", sa.Text, nullable=False),
        sa.Column("descripcion_en", sa.Text, nullable=False),
        sa.Column("creado", TS, server_default=AHORA, nullable=False),
        sa.Column("actualizado", TS, server_default=AHORA, nullable=False),
        sa.PrimaryKeyConstraint("id", name="pk_objeto_personal"),
        sa.ForeignKeyConstraint(
            ["cuenta_id"], ["cuenta.id"], name="fk_objeto_personal_cuenta_id", ondelete="CASCADE"
        ),
        sa.CheckConstraint(
            "char_length(btrim(alias)) BETWEEN 1 AND 80",
            name=op.f("ck_objeto_personal_alias_longitud"),
        ),
        sa.CheckConstraint(
            "char_length(btrim(descripcion_en)) BETWEEN 1 AND 120",
            name=op.f("ck_objeto_personal_descripcion_longitud"),
        ),
    )
    op.create_index(
        "uq_objeto_personal_cuenta_alias",
        "objeto_personal",
        ["cuenta_id", sa.text("lower(alias)")],
        unique=True,
    )

    # ---------------------------------------------------- métricas seudónimas (sin cuenta)
    op.create_table(
        "dispositivo",
        sa.Column("id", UUID, server_default=UUID_ALEATORIO, nullable=False),
        sa.Column("hash_token", sa.Text, nullable=False),
        sa.Column("modelo", sa.Text, nullable=False),
        sa.Column("version_app", sa.Text, nullable=False),
        sa.Column("registrado", TS, server_default=AHORA, nullable=False),
        sa.PrimaryKeyConstraint("id", name="pk_dispositivo"),
        sa.UniqueConstraint("hash_token", name="uq_dispositivo_hash_token"),
        sa.CheckConstraint(
            "hash_token ~ '^[0-9a-f]{64}$'", name=op.f("ck_dispositivo_hash_sha256")
        ),
        sa.CheckConstraint(
            "modelo ~ '^[A-Za-z0-9,._ -]{1,32}$'", name=op.f("ck_dispositivo_modelo_formato")
        ),
        sa.CheckConstraint(
            "version_app ~ '^[A-Za-z0-9.()+ -]{1,24}$'", name=op.f("ck_dispositivo_version_formato")
        ),
    )

    op.create_table(
        "escenario",
        sa.Column("id", sa.Integer, sa.Identity(always=True), nullable=False),
        sa.Column("nombre", sa.Text, nullable=False),
        sa.PrimaryKeyConstraint("id", name="pk_escenario"),
        sa.UniqueConstraint("nombre", name="uq_escenario_nombre"),
        sa.CheckConstraint(
            "char_length(btrim(nombre)) BETWEEN 1 AND 120",
            name=op.f("ck_escenario_nombre_longitud"),
        ),
    )

    op.create_table(
        "sesion_busqueda",
        sa.Column("id", UUID, nullable=False),
        sa.Column("dispositivo_id", UUID, nullable=False),
        sa.Column("escenario_id", sa.Integer, nullable=True),
        sa.Column("objeto_en", sa.Text, nullable=True),
        sa.Column("origen_vector", sa.Text, nullable=False),
        sa.Column("resultado", sa.Text, nullable=False),
        sa.Column("duracion_ms", sa.Integer, nullable=False),
        sa.Column("fps_medio", sa.REAL, nullable=True),
        sa.Column("inicio", TS, nullable=False),
        sa.Column("recibida", TS, server_default=AHORA, nullable=False),
        sa.PrimaryKeyConstraint("id", name="pk_sesion_busqueda"),
        sa.ForeignKeyConstraint(
            ["dispositivo_id"],
            ["dispositivo.id"],
            name="fk_sesion_busqueda_dispositivo_id",
            ondelete="CASCADE",
        ),
        sa.ForeignKeyConstraint(
            ["escenario_id"],
            ["escenario.id"],
            name="fk_sesion_busqueda_escenario_id",
            ondelete="SET NULL",
        ),
        sa.CheckConstraint(
            "origen_vector IN ('diccionario', 'codificador', 'personal')",
            name=op.f("ck_sesion_busqueda_origen_valido"),
        ),
        sa.CheckConstraint(
            "resultado IN ('encontrado', 'cancelado', 'tiempo')",
            name=op.f("ck_sesion_busqueda_resultado_valido"),
        ),
        sa.CheckConstraint(
            "objeto_en IS NULL OR "
            "(origen_vector = 'diccionario' AND objeto_en ~ '^[a-z0-9 -]{1,40}$')",
            name=op.f("ck_sesion_busqueda_objeto_solo_diccionario"),
        ),
        sa.CheckConstraint(
            "duracion_ms >= 0", name=op.f("ck_sesion_busqueda_duracion_no_negativa")
        ),
        sa.CheckConstraint(
            "fps_medio IS NULL OR fps_medio BETWEEN 0 AND 240",
            name=op.f("ck_sesion_busqueda_fps_rango"),
        ),
    )
    op.create_index("ix_sesion_busqueda_dispositivo_id", "sesion_busqueda", ["dispositivo_id"])
    op.create_index("ix_sesion_busqueda_escenario_id", "sesion_busqueda", ["escenario_id"])
    op.create_index("ix_sesion_busqueda_inicio", "sesion_busqueda", ["inicio"])

    op.execute(FUNCION_DATOS)
    op.create_table(
        "evento",
        sa.Column("id", sa.BigInteger, sa.Identity(always=True), nullable=False),
        sa.Column("sesion_id", UUID, nullable=False),
        sa.Column("tipo", sa.Text, nullable=False),
        sa.Column("t_ms", sa.Integer, nullable=False),
        sa.Column("datos", pg.JSONB, server_default=sa.text("'{}'::jsonb"), nullable=False),
        sa.PrimaryKeyConstraint("id", name="pk_evento"),
        sa.ForeignKeyConstraint(
            ["sesion_id"], ["sesion_busqueda.id"], name="fk_evento_sesion_id", ondelete="CASCADE"
        ),
        sa.CheckConstraint(
            "tipo IN ('latencia', 'aviso', 'deteccion', 'verificacion')",
            name=op.f("ck_evento_tipo_valido"),
        ),
        sa.CheckConstraint("t_ms >= 0", name=op.f("ck_evento_t_no_negativo")),
        sa.CheckConstraint("datos_de_evento_validos(datos)", name=op.f("ck_evento_datos_validos")),
    )
    op.create_index("ix_evento_sesion_id_t_ms", "evento", ["sesion_id", "t_ms"])
    op.create_index("ix_evento_tipo", "evento", ["tipo"])

    # ------------------------------------------- vistas de solo lectura para Grafana (AD-16)
    op.execute("CREATE SCHEMA panel")
    op.execute(VISTA_SESIONES)
    op.execute(VISTA_EVENTOS)
    op.execute(
        f"""
        DO $$ BEGIN
            IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '{ROL_PANEL}') THEN
                CREATE ROLE {ROL_PANEL} NOLOGIN;
            END IF;
        END $$
        """
    )
    op.execute(f"GRANT USAGE ON SCHEMA panel TO {ROL_PANEL}")
    op.execute(f"GRANT SELECT ON ALL TABLES IN SCHEMA panel TO {ROL_PANEL}")


def downgrade() -> None:
    # El rol es global al servidor PostgreSQL: se le quitan los permisos de esta base de datos,
    # pero no se borra (otra base de datos del mismo servidor puede usarlo).
    op.execute(f"REVOKE ALL ON ALL TABLES IN SCHEMA panel FROM {ROL_PANEL}")
    op.execute(f"REVOKE ALL ON SCHEMA panel FROM {ROL_PANEL}")
    op.execute("DROP SCHEMA panel CASCADE")
    op.drop_table("evento")
    op.execute("DROP FUNCTION datos_de_evento_validos(jsonb)")
    op.drop_table("sesion_busqueda")
    op.drop_table("escenario")
    op.drop_table("dispositivo")
    op.drop_table("objeto_personal")
    op.drop_table("preferencias")
    op.drop_table("token_refresco")
    op.drop_table("cuenta")
