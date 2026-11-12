# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Entorno de Alembic: aplica las migraciones a la base de datos indicada en BD_URL."""

from alembic import context
from sqlalchemy import create_engine

from plataforma.configuracion import url_bd
from plataforma.modelos import Base

target_metadata = Base.metadata


def _incluir(objeto, nombre, tipo, reflejado, comparado_con) -> bool:
    # El esquema «panel» solo tiene vistas escritas a mano en las migraciones.
    return not (tipo == "table" and getattr(objeto, "schema", None) == "panel")


def migrar_sin_conexion() -> None:
    context.configure(url=url_bd(), target_metadata=target_metadata, literal_binds=True)
    with context.begin_transaction():
        context.run_migrations()


def migrar() -> None:
    url = context.config.attributes.get("url") or url_bd()
    motor = create_engine(url)
    with motor.connect() as conexion:
        context.configure(
            connection=conexion,
            target_metadata=target_metadata,
            include_object=_incluir,
            compare_type=True,
            compare_server_default=True,
        )
        with context.begin_transaction():
            context.run_migrations()
    motor.dispose()


if context.is_offline_mode():
    migrar_sin_conexion()
else:
    migrar()
