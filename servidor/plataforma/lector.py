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
import sys

from sqlalchemy import Engine, create_engine

from plataforma.configuracion import url_bd
from plataforma.usuarios_bd import crear_usuario

ROL_PANEL = "panel_lectura"
CONEXIONES_MAXIMAS = 10


def crear(motor: Engine, usuario: str, clave: str) -> None:
    """Crea o actualiza el usuario de solo lectura. ValueError si el nombre o la clave no valen."""
    crear_usuario(
        motor,
        usuario,
        clave,
        rol=ROL_PANEL,
        conexiones=CONEXIONES_MAXIMAS,
        ajustes={
            "default_transaction_read_only": "on",
            "statement_timeout": "15s",
            "search_path": "panel",
        },
    )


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
