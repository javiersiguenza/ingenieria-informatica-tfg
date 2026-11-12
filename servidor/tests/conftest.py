# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Las pruebas usan un PostgreSQL real (el de compose.desarrollo.yml o el de la integración
continua): crean una base de datos temporal, le aplican las migraciones y la borran al acabar."""

import os
import uuid
from pathlib import Path

import pytest
from alembic import command
from alembic.config import Config
from sqlalchemy import create_engine, text
from sqlalchemy.engine import make_url

RAIZ = Path(__file__).resolve().parent.parent


def _leer_env() -> None:
    """Carga servidor/.env si BD_URL no está ya en el entorno (comodidad en local)."""
    fichero = RAIZ / ".env"
    if "BD_URL" in os.environ or not fichero.exists():
        return
    for linea in fichero.read_text(encoding="utf-8").splitlines():
        if "=" in linea and not linea.lstrip().startswith("#"):
            clave, valor = linea.split("=", 1)
            os.environ.setdefault(clave.strip(), valor.strip())


def config_alembic(url: str) -> Config:
    cfg = Config(str(RAIZ / "alembic.ini"))
    cfg.set_main_option("script_location", str(RAIZ / "migraciones"))
    cfg.attributes["url"] = url
    return cfg


@pytest.fixture(scope="session")
def url_temporal():
    """URL de una base de datos vacía y exclusiva de esta ejecución."""
    _leer_env()
    if "BD_URL" not in os.environ:
        pytest.skip("Sin BD_URL: arranca el PostgreSQL de desarrollo (ver servidor/README.md)")
    base = make_url(os.environ["BD_URL"])
    nombre = f"prueba_{uuid.uuid4().hex[:12]}"
    admin = create_engine(base, isolation_level="AUTOCOMMIT")
    with admin.connect() as c:
        c.execute(text(f'CREATE DATABASE "{nombre}"'))
    try:
        yield base.set(database=nombre).render_as_string(hide_password=False)
    finally:
        with admin.connect() as c:
            c.execute(text(f'DROP DATABASE "{nombre}" WITH (FORCE)'))
        admin.dispose()


@pytest.fixture(scope="session")
def motor(url_temporal):
    command.upgrade(config_alembic(url_temporal), "head")
    motor = create_engine(url_temporal)
    yield motor
    motor.dispose()


@pytest.fixture
def bd(motor):
    """Conexión dentro de una transacción que se deshace al terminar cada prueba."""
    with motor.connect() as conexion:
        transaccion = conexion.begin()
        try:
            yield conexion
        finally:
            transaccion.rollback()
