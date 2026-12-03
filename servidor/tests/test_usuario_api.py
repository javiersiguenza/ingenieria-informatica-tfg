# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Usuario de mínimos privilegios de la API (S10, RNF-09).

Que la API funciona con él lo demuestran el resto de pruebas de la API, que se conectan con este
usuario (fixture motor_api). Aquí se comprueba lo contrario: lo que no puede hacer.
"""

import importlib
import uuid

import pytest
from sqlalchemy import create_engine, text
from sqlalchemy.engine import make_url
from sqlalchemy.exc import DBAPIError

from plataforma import usuario_api
from tests.conftest import consulta

PERMISOS = importlib.import_module("migraciones.versions.0003_rol_de_la_api").PERMISOS | (
    importlib.import_module("migraciones.versions.0005_panel_de_administracion").PERMISOS_API
)
ID = "00000000-0000-0000-0000-000000000001"


def _rechaza(motor_api, sql: str) -> None:
    with motor_api.connect() as conexion, pytest.raises(DBAPIError) as error:
        conexion.execute(text(sql))
    assert "permission denied" in str(error.value) or "must be" in str(error.value), error.value


def _permisos_del_rol(motor) -> dict[str, set[str]]:
    filas = consulta(
        motor,
        "SELECT table_name, privilege_type FROM information_schema.role_table_grants "
        "WHERE grantee = :r",
        r=usuario_api.ROL_API,
    )
    permisos: dict[str, set[str]] = {}
    for tabla, permiso in filas:
        permisos.setdefault(tabla, set()).add(permiso)
    return permisos


def _esperados(tabla: str) -> set[str]:
    return {p.split(" (")[0].strip() for p in PERMISOS[tabla].split(",")} - {""}


def test_el_usuario_no_tiene_atributos_de_administracion(motor, motor_api):
    fila = consulta(
        motor,
        "SELECT rolsuper, rolcreatedb, rolcreaterole, rolreplication, rolbypassrls, "
        "rolconnlimit FROM pg_roles WHERE rolname = :u",
        u=motor_api.url.username,
    )
    assert fila == [(False, False, False, False, False, usuario_api.CONEXIONES_MAXIMAS)]


def test_el_usuario_no_es_propietario_de_nada(motor, motor_api):
    assert consulta(
        motor,
        "SELECT count(*) FROM pg_class c JOIN pg_roles r ON r.oid = c.relowner "
        "WHERE r.rolname = :u",
        u=motor_api.url.username,
    ) == [(0,)]


def test_tiempos_limitados(motor_api):
    with motor_api.connect() as conexion:
        assert conexion.execute(text("SHOW statement_timeout")).scalar_one() == "30s"
        assert conexion.execute(text("SHOW idle_in_transaction_session_timeout")).scalar_one() in (
            "1min",
            "60s",
        )


def test_permisos_exactos_por_tabla(motor):
    """Cada tabla tiene exactamente los permisos de la migración 0003, ni uno más."""
    concedidos = _permisos_del_rol(motor)
    columnas = consulta(
        motor,
        "SELECT table_name, column_name, privilege_type "
        "FROM information_schema.column_privileges WHERE grantee = :r "
        "AND (table_name, privilege_type) NOT IN "
        "(SELECT table_name, privilege_type FROM information_schema.role_table_grants "
        " WHERE grantee = :r)",
        r=usuario_api.ROL_API,
    )
    for tabla in PERMISOS:
        esperados = _esperados(tabla)
        if tabla == "cuenta":
            assert columnas == [("cuenta", "hash_contrasena", "UPDATE")]
            esperados -= {"UPDATE"}
        assert concedidos.get(tabla, set()) == esperados, tabla
    assert set(concedidos) <= set(PERMISOS)


def test_cada_tabla_tiene_permisos_decididos(motor):
    """Una tabla nueva obliga a decidir sus permisos en una migración (aunque sean ninguno)."""
    tablas = {
        t
        for (t,) in consulta(
            motor,
            "SELECT tablename FROM pg_tables WHERE schemaname = 'public' "
            "AND tablename <> 'alembic_version'",
        )
    }
    assert tablas == set(PERMISOS)


@pytest.mark.parametrize(
    "sql",
    [
        "CREATE TABLE intrusa (x int)",
        "DROP TABLE evento",
        "ALTER TABLE cuenta ADD COLUMN x int",
        "TRUNCATE cuenta CASCADE",
        "CREATE ROLE intruso",
        "UPDATE cuenta SET email = 'otro@example.com'",
        f"INSERT INTO escenario (nombre) VALUES ('{uuid.uuid4().hex}')",
        "DELETE FROM escenario",
        "SELECT * FROM evento",
        "DELETE FROM evento",
        "SELECT * FROM panel.busquedas",
        "SELECT * FROM alembic_version",
        "SELECT * FROM pg_authid",
        "COPY cuenta TO PROGRAM 'cat'",
        "SELECT pg_read_file('/etc/passwd')",
        "CREATE SCHEMA intruso",
        f"UPDATE sesion_busqueda SET resultado = 'encontrado' WHERE id = '{ID}'",
    ],
)
def test_lo_que_la_api_no_puede_hacer(motor_api, sql):
    _rechaza(motor_api, sql)


@pytest.mark.parametrize(
    ("usuario", "clave"),
    [
        ('api"; DROP TABLE cuenta; --', "clave-de-pruebas-0123456789"),
        ("API", "clave-de-pruebas-0123456789"),
        ("", "clave-de-pruebas-0123456789"),
        ("api_escritura", "clave-de-pruebas-0123456789"),
        ("api_corto", "corta"),
    ],
)
def test_usuario_o_clave_no_validos(motor, usuario, clave):
    with pytest.raises(ValueError):
        usuario_api.crear(motor, usuario, clave)
    if usuario != usuario_api.ROL_API:
        assert consulta(motor, "SELECT count(*) FROM pg_roles WHERE rolname = :u", u=usuario) == [
            (0,)
        ]


def test_no_se_degrada_al_propietario(motor):
    """Un error en el .env (API_BD_USUARIO = POSTGRES_USER) no le quita privilegios al dueño."""
    propietario = make_url(str(motor.url)).username
    with pytest.raises(ValueError):
        usuario_api.crear(motor, propietario, "clave-de-pruebas-0123456789")
    assert consulta(
        motor, "SELECT rolcanlogin FROM pg_roles WHERE rolname = :u", u=propietario
    ) == [(True,)]


def test_repetir_la_creacion_cambia_la_clave(motor, motor_api):
    usuario, clave = motor_api.url.username, motor_api.url.password
    usuario_api.crear(motor, usuario, "otra-clave-de-pruebas-9876543210")
    vieja = create_engine(motor_api.url)
    try:
        with pytest.raises(DBAPIError), vieja.connect():
            pass
    finally:
        vieja.dispose()
        usuario_api.crear(motor, usuario, clave)  # como estaba, para las demás pruebas
