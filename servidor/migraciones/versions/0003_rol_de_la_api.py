# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Rol de mínimos privilegios de la API (S10, RNF-09).

Revisión: 0003
Anterior: 0002

Hasta S10 la API se conectaba con el usuario propietario de la base de datos (superusuario en la
imagen oficial de PostgreSQL): un fallo de la API daba acceso a todo el servidor de base de
datos. Ahora se conecta con un usuario que hereda el rol «api_escritura», que solo puede leer y
escribir sus tablas, con el permiso justo que necesita cada una:

- sin CREATE, ALTER, DROP, TRUNCATE, REFERENCES ni TRIGGER en ninguna tabla;
- «escenario» es de solo lectura (los escenarios los crea el supervisor por consola);
- «evento» solo admite INSERT (la API nunca lee, cambia ni borra eventos sueltos);
- sin permisos sobre el esquema «panel» (eso es de Grafana).

Los borrados en cascada (cuenta → tokens, dispositivo → búsquedas → eventos) no necesitan DELETE
en las tablas hijas: PostgreSQL ejecuta las acciones de las claves ajenas como propietario.
El usuario con contraseña lo crea plataforma.usuario_api después de las migraciones.
"""

from alembic import op

revision = "0003"
down_revision = "0002"
branch_labels = None
depends_on = None

ROL_API = "api_escritura"

# Tabla → permisos. Si una tabla nueva no se añade aquí, la API no puede usarla (falla seguro).
PERMISOS = {
    # Solo se cambia el hash al recalcularlo con parámetros nuevos de Argon2id (S02).
    "cuenta": "SELECT, INSERT, UPDATE (hash_contrasena), DELETE",
    "token_refresco": "SELECT, INSERT, UPDATE, DELETE",
    "preferencias": "SELECT, INSERT, UPDATE",
    "objeto_personal": "SELECT, INSERT, UPDATE, DELETE",
    "dispositivo": "SELECT, INSERT, DELETE",
    "escenario": "SELECT",
    "sesion_busqueda": "SELECT, INSERT",
    "evento": "INSERT",
}


def upgrade() -> None:
    op.execute(
        f"""
        DO $$ BEGIN
            IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '{ROL_API}') THEN
                CREATE ROLE {ROL_API} NOLOGIN;
            END IF;
        END $$
        """
    )
    op.execute(f"GRANT USAGE ON SCHEMA public TO {ROL_API}")
    for tabla, permisos in PERMISOS.items():
        op.execute(f"GRANT {permisos} ON {tabla} TO {ROL_API}")


def downgrade() -> None:
    # Como con panel_lectura, el rol es global al servidor PostgreSQL: se le quitan los permisos
    # de esta base de datos, pero no se borra.
    op.execute(f"REVOKE ALL ON ALL TABLES IN SCHEMA public FROM {ROL_API}")
    op.execute(f"REVOKE ALL ON SCHEMA public FROM {ROL_API}")
