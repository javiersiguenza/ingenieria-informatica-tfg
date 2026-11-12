# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Usuario de PostgreSQL con el que se conecta Grafana (AD-16).

Solo hereda el rol «panel_lectura» que crean las migraciones: lee las vistas del esquema «panel»
y nada más (ni emails, ni hashes, ni tokens). Además sus transacciones son de solo lectura y sus
consultas se cortan a los 15 s, para que un panel mal escrito no bloquee la base de datos.

Uso, con BD_URL, GRAFANA_BD_USUARIO y GRAFANA_BD_CLAVE en el entorno, después de las migraciones:
    python -m plataforma.lector
Se puede repetir: si el usuario ya existe solo le cambia la contraseña y repasa sus ajustes.
"""

import os
import re
import sys

from psycopg import sql
from sqlalchemy import Engine, create_engine, text

from plataforma.configuracion import url_bd

ROL_PANEL = "panel_lectura"
CONEXIONES_MAXIMAS = 10
_NOMBRE = re.compile(r"[a-z_][a-z0-9_]{0,62}")


def crear(motor: Engine, usuario: str, clave: str) -> None:
    """Crea o actualiza el usuario de solo lectura. ValueError si el nombre o la clave no valen."""
    if not _NOMBRE.fullmatch(usuario) or usuario == ROL_PANEL:
        raise ValueError("Nombre de usuario no válido (minúsculas, cifras y guion bajo)")
    if len(clave) < 16:
        raise ValueError("La contraseña debe tener al menos 16 caracteres")
    nombre, secreto = sql.Identifier(usuario), sql.Literal(clave)
    with motor.begin() as conexion:
        existe = conexion.execute(
            text("SELECT rolsuper FROM pg_roles WHERE rolname = :u"), {"u": usuario}
        ).one_or_none()
        if existe is not None and existe.rolsuper:
            raise ValueError("Ese usuario es superusuario: elige otro nombre para Grafana")
        accion = sql.SQL("ALTER ROLE" if existe else "CREATE ROLE")
        ordenes = [
            sql.SQL(
                "{} {} LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION INHERIT "
                "CONNECTION LIMIT {} PASSWORD {}"
            ).format(accion, nombre, sql.Literal(CONEXIONES_MAXIMAS), secreto),
            sql.SQL("GRANT {} TO {}").format(sql.Identifier(ROL_PANEL), nombre),
            sql.SQL("ALTER ROLE {} SET default_transaction_read_only = on").format(nombre),
            sql.SQL("ALTER ROLE {} SET statement_timeout = '15s'").format(nombre),
            sql.SQL("ALTER ROLE {} SET search_path = panel").format(nombre),
        ]
        crudo = conexion.connection.driver_connection
        for orden in ordenes:
            conexion.exec_driver_sql(orden.as_string(crudo))


def main() -> int:
    usuario = os.environ.get("GRAFANA_BD_USUARIO", "")
    clave = os.environ.get("GRAFANA_BD_CLAVE", "")
    try:
        crear(create_engine(url_bd()), usuario, clave)
    except ValueError as error:
        print(f"{error} (GRAFANA_BD_USUARIO y GRAFANA_BD_CLAVE, ver .env.ejemplo)", file=sys.stderr)
        return 1
    print(f"Usuario de solo lectura «{usuario}» listo")
    return 0


if __name__ == "__main__":
    sys.exit(main())
