# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Las pruebas usan un PostgreSQL real (el de compose.desarrollo.yml o el de la integración
continua): crean una base de datos temporal, le aplican las migraciones y la borran al acabar."""

import dataclasses
import os
import uuid
from pathlib import Path

import pytest
from alembic import command
from alembic.config import Config
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, text
from sqlalchemy.engine import make_url

from plataforma import lector, usuario_api
from plataforma.api import crear_app
from plataforma.configuracion import Ajustes

RAIZ = Path(__file__).resolve().parent.parent
SECRETO = "secreto-de-pruebas-con-mas-de-32-bytes-0123456789"
EMAIL, CLAVE = "ana@example.com", "una frase larga 1"
ALTA = {"email": EMAIL, "contrasena": CLAVE}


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


@pytest.fixture(scope="session")
def motor_api(motor):
    """Conexión con el usuario de mínimos privilegios de la API (S10), como en la composición.

    Todas las pruebas de la API la usan: si una ruta necesita un permiso que el rol no tiene,
    falla aquí y no en el VPS. El usuario es global al servidor PostgreSQL: se borra al acabar.
    """
    usuario = f"api_prueba_{uuid.uuid4().hex[:10]}"
    clave = "clave-de-pruebas-de-la-api-0123456789"
    usuario_api.crear(motor, usuario, clave)
    como_api = create_engine(motor.url.set(username=usuario, password=clave))
    try:
        yield como_api
    finally:
        como_api.dispose()
        with motor.begin() as conexion:
            conexion.execute(text(f'DROP OWNED BY "{usuario}"'))
            conexion.execute(text(f'DROP ROLE "{usuario}"'))


@pytest.fixture(scope="session")
def motor_lector(motor):
    """Conexión a la base de datos temporal con un usuario creado por plataforma.lector. Los
    roles son globales al servidor PostgreSQL: se le da un nombre único y se borra al acabar."""
    usuario, clave = f"lector_prueba_{uuid.uuid4().hex[:10]}", "clave-de-pruebas-0123456789"
    lector.crear(motor, usuario, clave)
    como_lector = create_engine(motor.url.set(username=usuario, password=clave))
    try:
        yield como_lector
    finally:
        como_lector.dispose()
        with motor.begin() as conexion:
            conexion.execute(text(f'DROP ROLE "{usuario}"'))


@pytest.fixture
def bd(motor):
    """Conexión dentro de una transacción que se deshace al terminar cada prueba."""
    with motor.connect() as conexion:
        transaccion = conexion.begin()
        try:
            yield conexion
        finally:
            transaccion.rollback()


# ------------------------------------------------------------------- pruebas de la API


@pytest.fixture
def ajustes(url_temporal):
    # Límites holgados: los estrictos se prueban aparte.
    return Ajustes(
        bd_url=url_temporal,
        jwt_secreto=SECRETO,
        altas_por_hora=100,
        intentos_por_minuto=100,
        fallos_por_email=100,
        dispositivos_por_hora=100,
        lotes_por_minuto=100,
    )


@pytest.fixture
def api(motor, motor_api, ajustes):
    with TestClient(crear_app(ajustes, motor_api)) as cliente:
        yield cliente
    with motor.begin() as conexion:
        conexion.execute(text("TRUNCATE cuenta, dispositivo, escenario RESTART IDENTITY CASCADE"))


def api_con(motor, ajustes, **cambios) -> TestClient:
    return TestClient(crear_app(dataclasses.replace(ajustes, **cambios), motor))


def cabecera(tokens: dict) -> dict:
    return {"Authorization": f"Bearer {tokens['token_acceso']}"}


def alta(api, **cambios) -> dict:
    respuesta = api.post("/v1/cuentas", json=ALTA | cambios)
    assert respuesta.status_code == 201, respuesta.text
    return respuesta.json()


def consulta(motor, sql: str, **parametros):
    with motor.connect() as conexion:
        return conexion.execute(text(sql), parametros).all()
