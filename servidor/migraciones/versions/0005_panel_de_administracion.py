# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Panel de administración propio, «Rastro Admin» (A01–A04).

Revisión: 0005
Anterior: 0004

- Tablas del panel, sin claves hacia las cuentas ni hacia las métricas: administrador,
  sesion_admin, auditoria (solo inserción, protegida por un disparador) y configuracion.
- cuenta.bloqueada_en, escenario.archivado y sesion_busqueda.motivo_exclusion.
- Rol «admin_gestion» con el permiso justo por tabla y por columna: no puede leer los hashes de
  contraseñas ni de tokens, ni crear administradores, ni cambiar el esquema.
- La API puede leer «configuracion» (recepción de métricas abierta o cerrada en caliente).
- Las vistas panel.* de los resultados dejan fuera las búsquedas apartadas del análisis.
"""

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects.postgresql import JSONB, TIMESTAMP

revision = "0005"
down_revision = "0004"
branch_labels = None
depends_on = None

ROL_ADMIN = "admin_gestion"
ROL_API = "api_escritura"

MOTIVOS = "'segundo_plano', 'prueba_fallida', 'error_protocolo', 'duplicada', 'otro'"
ACCIONES = ", ".join(
    f"'{a}'"
    for a in (
        "entrar",
        "entrar_fallido",
        "salir",
        "cuenta_bloquear",
        "cuenta_desbloquear",
        "cuenta_cerrar_sesiones",
        "cuenta_borrar",
        "cuenta_ver_email",
        "cuenta_exportar",
        "instalacion_borrar",
        "escenario_crear",
        "escenario_renombrar",
        "escenario_archivar",
        "escenario_restaurar",
        "busqueda_excluir",
        "busqueda_incluir",
        "evaluacion_exportar",
        "metricas_cerrar",
        "metricas_abrir",
    )
)

# Tabla → permisos del panel. Una tabla que no esté aquí, el panel no la puede tocar.
PERMISOS_ADMIN = {
    "cuenta": "SELECT (id, email, creada, bloqueada_en), UPDATE (bloqueada_en), DELETE",
    "token_refresco": "SELECT (id, cuenta_id, familia_id, creado, caduca, revocado), "
    "UPDATE (revocado)",
    "preferencias": "SELECT",
    "objeto_personal": "SELECT",
    "dispositivo": "SELECT (id, modelo, version_app, registrado), DELETE",
    "escenario": "SELECT, INSERT (nombre), UPDATE (nombre, archivado)",
    "sesion_busqueda": "SELECT, UPDATE (motivo_exclusion)",
    "evento": "SELECT",
    "administrador": "SELECT, UPDATE (hash_contrasena, totp_ultimo_paso, codigos_recuperacion, "
    "fallos, bloqueado_hasta, ultimo_acceso)",
    "sesion_admin": "SELECT, INSERT, UPDATE (ultimo_uso), DELETE",
    "auditoria": "SELECT, INSERT",
    "configuracion": "SELECT, UPDATE (valor, modificado, modificado_por)",
}

# Permisos de la API sobre las tablas nuevas (S10: cada tabla decide los suyos, aunque sean
# ninguno). Solo lee la configuración; las tablas del panel le son inaccesibles.
PERMISOS_API = {
    "configuracion": "SELECT",
    "administrador": "",
    "sesion_admin": "",
    "auditoria": "",
}

# Vistas de los paneles de resultados que tienen que dejar fuera las búsquedas apartadas.
VISTAS_CON_FILTRO = ("latencias", "detecciones", "avisos", "verificaciones")
FILTRO = "s.motivo_exclusion IS NULL"


def _ahora(nombre: str) -> sa.Column:
    return sa.Column(nombre, TIMESTAMP(timezone=True), nullable=False, server_default=sa.func.now())


def upgrade() -> None:
    op.add_column("cuenta", sa.Column("bloqueada_en", TIMESTAMP(timezone=True)))
    op.add_column(
        "escenario",
        sa.Column("archivado", sa.Boolean(), nullable=False, server_default=sa.text("false")),
    )
    op.add_column("sesion_busqueda", sa.Column("motivo_exclusion", sa.Text()))
    op.create_check_constraint(
        "motivo_exclusion_valido",
        "sesion_busqueda",
        f"motivo_exclusion IS NULL OR motivo_exclusion IN ({MOTIVOS})",
    )

    op.create_table(
        "administrador",
        sa.Column("id", sa.Integer(), sa.Identity(always=True), primary_key=True),
        sa.Column("usuario", sa.Text(), nullable=False),
        sa.Column("hash_contrasena", sa.Text(), nullable=False),
        sa.Column("totp_cifrado", sa.Text(), nullable=False),
        sa.Column("totp_ultimo_paso", sa.BigInteger(), nullable=False, server_default="0"),
        sa.Column(
            "codigos_recuperacion",
            JSONB(),
            nullable=False,
            server_default=sa.text("'[]'::jsonb"),
        ),
        sa.Column("fallos", sa.Integer(), nullable=False, server_default="0"),
        sa.Column("bloqueado_hasta", TIMESTAMP(timezone=True)),
        _ahora("creado"),
        sa.Column("ultimo_acceso", TIMESTAMP(timezone=True)),
        sa.Column("activo", sa.Boolean(), nullable=False, server_default=sa.text("true")),
        sa.UniqueConstraint("usuario"),
        sa.CheckConstraint("usuario ~ '^[a-z][a-z0-9_.-]{2,31}$'", name="usuario_formato"),
        sa.CheckConstraint("left(hash_contrasena, 10) = '$argon2id$'", name="hash_argon2id"),
        sa.CheckConstraint("jsonb_typeof(codigos_recuperacion) = 'array'", name="codigos_lista"),
        sa.CheckConstraint("fallos >= 0", name="fallos_no_negativo"),
    )
    op.create_table(
        "sesion_admin",
        sa.Column("hash_id", sa.Text(), primary_key=True),
        sa.Column(
            "administrador_id",
            sa.Integer(),
            sa.ForeignKey("administrador.id", ondelete="CASCADE"),
            nullable=False,
        ),
        _ahora("creada"),
        _ahora("ultimo_uso"),
        sa.Column("caduca", TIMESTAMP(timezone=True), nullable=False),
        sa.CheckConstraint("hash_id ~ '^[0-9a-f]{64}$'", name="hash_sha256"),
        sa.CheckConstraint("caduca > creada", name="caducidad_posterior"),
    )
    op.create_index("ix_sesion_admin_administrador_id", "sesion_admin", ["administrador_id"])
    op.create_table(
        "auditoria",
        sa.Column("id", sa.BigInteger(), sa.Identity(always=True), primary_key=True),
        _ahora("momento"),
        sa.Column("administrador", sa.Text()),
        sa.Column("accion", sa.Text(), nullable=False),
        sa.Column("objetivo", sa.Text()),
        sa.Column("motivo", sa.Text()),
        sa.Column("resultado", sa.Text(), nullable=False),
        sa.Column("ip", sa.Text()),
        sa.CheckConstraint(f"accion IN ({ACCIONES})", name="accion_valida"),
        sa.CheckConstraint("resultado IN ('ok', 'rechazado', 'error')", name="resultado_valido"),
        sa.CheckConstraint(
            "objetivo IS NULL OR char_length(objetivo) <= 120", name="objetivo_longitud"
        ),
        sa.CheckConstraint("motivo IS NULL OR char_length(motivo) <= 300", name="motivo_longitud"),
    )
    op.create_index("ix_auditoria_momento", "auditoria", ["momento"])
    # Inalterable: ni UPDATE, ni DELETE, ni TRUNCATE, tampoco para el propietario. Para borrarla
    # de verdad hay que desactivar el disparador a propósito (y eso no lo puede hacer el panel).
    op.execute(
        """
        CREATE FUNCTION auditoria_inalterable() RETURNS trigger LANGUAGE plpgsql AS $$
        BEGIN
            RAISE EXCEPTION 'La auditoría solo admite añadir entradas'
                USING ERRCODE = 'insufficient_privilege';
        END $$
        """
    )
    op.execute(
        "CREATE TRIGGER auditoria_sin_cambios BEFORE UPDATE OR DELETE ON auditoria "
        "FOR EACH ROW EXECUTE FUNCTION auditoria_inalterable()"
    )
    op.execute(
        "CREATE TRIGGER auditoria_sin_vaciado BEFORE TRUNCATE ON auditoria "
        "FOR EACH STATEMENT EXECUTE FUNCTION auditoria_inalterable()"
    )
    op.create_table(
        "configuracion",
        sa.Column("clave", sa.Text(), primary_key=True),
        sa.Column("valor", JSONB(), nullable=False),
        _ahora("modificado"),
        sa.Column("modificado_por", sa.Text()),
        sa.CheckConstraint("clave IN ('metricas_cerradas')", name="clave_valida"),
    )
    op.execute("INSERT INTO configuracion (clave, valor) VALUES ('metricas_cerradas', 'false')")

    # Vistas de resultados sin las búsquedas apartadas. Se reescriben a partir de su definición
    # actual para no duplicar aquí el SQL de la migración 0002.
    op.execute(
        f"""
        DO $$
        DECLARE v text;
        BEGIN
            EXECUTE 'CREATE OR REPLACE VIEW panel.busquedas AS '
                || rtrim(pg_get_viewdef('panel.busquedas'::regclass), '; ')
                || ' WHERE {FILTRO}';
            FOREACH v IN ARRAY ARRAY{list(VISTAS_CON_FILTRO)} LOOP
                EXECUTE format('CREATE OR REPLACE VIEW panel.%I AS %s AND {FILTRO}', v,
                               rtrim(pg_get_viewdef(format('panel.%I', v)::regclass), '; '));
            END LOOP;
        END $$
        """
    )

    op.execute(
        f"""
        DO $$ BEGIN
            IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '{ROL_ADMIN}') THEN
                CREATE ROLE {ROL_ADMIN} NOLOGIN;
            END IF;
        END $$
        """
    )
    op.execute(f"GRANT USAGE ON SCHEMA public TO {ROL_ADMIN}")
    for tabla, permisos in PERMISOS_ADMIN.items():
        op.execute(f"GRANT {permisos} ON {tabla} TO {ROL_ADMIN}")
    for tabla, permisos in PERMISOS_API.items():
        if permisos:
            op.execute(f"GRANT {permisos} ON {tabla} TO {ROL_API}")


def downgrade() -> None:
    op.execute(f"REVOKE ALL ON ALL TABLES IN SCHEMA public FROM {ROL_ADMIN}")
    op.execute(f"REVOKE ALL ON SCHEMA public FROM {ROL_ADMIN}")
    # Se quita el filtro de las vistas antes de borrar la columna en la que se apoya.
    op.execute(
        """
        DO $$
        DECLARE v text;
        BEGIN
            FOREACH v IN ARRAY ARRAY['busquedas', 'latencias', 'detecciones', 'avisos',
                                     'verificaciones'] LOOP
                EXECUTE format('CREATE OR REPLACE VIEW panel.%I AS %s', v,
                    regexp_replace(regexp_replace(
                        rtrim(pg_get_viewdef(format('panel.%I', v)::regclass), '; '),
                        '\\s*WHERE \\(s\\.motivo_exclusion IS NULL\\)$', ''),
                        ' AND \\(s\\.motivo_exclusion IS NULL\\)\\)$', ')'));
            END LOOP;
        END $$
        """
    )
    op.drop_table("configuracion")
    op.drop_table("auditoria")
    op.execute("DROP FUNCTION auditoria_inalterable()")
    op.drop_table("sesion_admin")
    op.drop_table("administrador")
    op.drop_constraint("ck_sesion_busqueda_motivo_exclusion_valido", "sesion_busqueda")
    op.drop_column("sesion_busqueda", "motivo_exclusion")
    op.drop_column("escenario", "archivado")
    op.drop_column("cuenta", "bloqueada_en")
