# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Usuarios de PostgreSQL con contraseña que heredan un rol creado por las migraciones.

Lo usan plataforma.lector (Grafana, rol panel_lectura) y plataforma.usuario_api (la API, rol
api_escritura). Los permisos viven en el rol, que versionan las migraciones; el usuario solo
aporta la contraseña, el límite de conexiones y sus ajustes de sesión.
"""

import re

from psycopg import sql
from sqlalchemy import Engine, text

_NOMBRE = re.compile(r"[a-z_][a-z0-9_]{0,62}")
CLAVE_MINIMA = 16


def crear_usuario(
    motor: Engine,
    usuario: str,
    clave: str,
    rol: str,
    conexiones: int,
    ajustes: dict[str, str],
) -> None:
    """Crea el usuario o, si ya existe, le cambia la contraseña y repasa sus ajustes.

    ValueError si el nombre o la clave no valen, si el nombre es el del rol, el del usuario con
    el que se ejecuta (el propietario de la base de datos) o el de un superusuario: así un error
    en el .env no puede quitarle los privilegios al propietario.
    """
    if not _NOMBRE.fullmatch(usuario) or usuario == rol:
        raise ValueError("Nombre de usuario no válido (minúsculas, cifras y guion bajo)")
    if len(clave) < CLAVE_MINIMA:
        raise ValueError(f"La contraseña debe tener al menos {CLAVE_MINIMA} caracteres")
    nombre, secreto = sql.Identifier(usuario), sql.Literal(clave)
    with motor.begin() as conexion:
        if conexion.execute(text("SELECT current_user")).scalar_one() == usuario:
            raise ValueError("Ese es el usuario propietario de la base de datos: elige otro nombre")
        existe = conexion.execute(
            text("SELECT rolsuper FROM pg_roles WHERE rolname = :u"), {"u": usuario}
        ).one_or_none()
        if existe is not None and existe.rolsuper:
            raise ValueError("Ese usuario es superusuario: elige otro nombre")
        accion = sql.SQL("ALTER ROLE" if existe else "CREATE ROLE")
        ordenes = [
            sql.SQL(
                "{} {} LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS "
                "INHERIT CONNECTION LIMIT {} PASSWORD {}"
            ).format(accion, nombre, sql.Literal(conexiones), secreto),
            sql.SQL("GRANT {} TO {}").format(sql.Identifier(rol), nombre),
        ]
        ordenes += [
            sql.SQL("ALTER ROLE {} SET {} = {}").format(
                nombre, sql.Identifier(parametro), sql.Literal(valor)
            )
            for parametro, valor in ajustes.items()
        ]
        crudo = conexion.connection.driver_connection
        for orden in ordenes:
            conexion.exec_driver_sql(orden.as_string(crudo))
