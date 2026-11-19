# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Usuario de PostgreSQL con el que se conecta la API (S10, RNF-09).

Hereda el rol «api_escritura» de la migración 0003: lee y escribe sus tablas con el permiso justo
de cada una, sin ser propietario de nada ni superusuario (no puede cambiar el esquema, borrar
tablas, crear usuarios ni leer ficheros del servidor). Además sus consultas se cortan a los 30 s
y una transacción abierta sin actividad durante 60 s se cierra, para que un fallo de la API no
deje bloqueos en la base de datos.

Uso, con BD_URL (la del propietario), API_BD_USUARIO y API_BD_CLAVE en el entorno, después de
las migraciones:
    python -m plataforma.usuario_api
Se puede repetir: si el usuario ya existe solo le cambia la contraseña y repasa sus ajustes.
"""

import os
import sys

from sqlalchemy import Engine, create_engine

from plataforma.configuracion import url_bd
from plataforma.usuarios_bd import crear_usuario

ROL_API = "api_escritura"
# La API usa el grupo de conexiones de SQLAlchemy por defecto (5 + 10 de desbordamiento) en un
# único proceso; el margen sirve para que un reinicio no choque con conexiones que aún se cierran.
CONEXIONES_MAXIMAS = 20


def crear(motor: Engine, usuario: str, clave: str) -> None:
    """Crea o actualiza el usuario de la API. ValueError si el nombre o la clave no valen."""
    crear_usuario(
        motor,
        usuario,
        clave,
        rol=ROL_API,
        conexiones=CONEXIONES_MAXIMAS,
        ajustes={
            "statement_timeout": "30s",
            "idle_in_transaction_session_timeout": "60s",
            "search_path": "public",
        },
    )


def main() -> int:
    usuario = os.environ.get("API_BD_USUARIO", "")
    clave = os.environ.get("API_BD_CLAVE", "")
    try:
        crear(create_engine(url_bd()), usuario, clave)
    except ValueError as error:
        print(f"{error} (API_BD_USUARIO y API_BD_CLAVE, ver .env.ejemplo)", file=sys.stderr)
        return 1
    print(f"Usuario de la API «{usuario}» listo")
    return 0


if __name__ == "__main__":
    sys.exit(main())
