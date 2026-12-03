# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Usuario de PostgreSQL del panel de administración (A01). Hereda el rol «admin_gestion» de la
migración 0005: permisos por tabla y por columna, sin leer hashes ni crear administradores.

Uso, con BD_URL (la del propietario), ADMIN_BD_USUARIO y ADMIN_BD_CLAVE en el entorno:
    python -m plataforma.usuario_admin
"""

import os
import sys

from sqlalchemy import Engine, create_engine

from plataforma.configuracion import url_bd
from plataforma.usuarios_bd import crear_usuario

ROL_ADMIN = "admin_gestion"
CONEXIONES_MAXIMAS = 8  # grupo de 3 + 5 de desbordamiento


def crear(motor: Engine, usuario: str, clave: str) -> None:
    crear_usuario(
        motor,
        usuario,
        clave,
        rol=ROL_ADMIN,
        conexiones=CONEXIONES_MAXIMAS,
        ajustes={
            "statement_timeout": "30s",
            "idle_in_transaction_session_timeout": "60s",
            "search_path": "public",
        },
    )


def main() -> int:
    usuario = os.environ.get("ADMIN_BD_USUARIO", "")
    clave = os.environ.get("ADMIN_BD_CLAVE", "")
    if not clave:
        print("Sin ADMIN_BD_CLAVE: no se crea el usuario del panel de administración")
        return 0
    try:
        crear(create_engine(url_bd()), usuario, clave)
    except ValueError as error:
        print(f"{error} (ADMIN_BD_USUARIO y ADMIN_BD_CLAVE, ver .env.ejemplo)", file=sys.stderr)
        return 1
    print(f"Usuario del panel de administración «{usuario}» listo")
    return 0


if __name__ == "__main__":
    sys.exit(main())
