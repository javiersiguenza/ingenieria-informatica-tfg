# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Pruebas del panel de administración: las vistas de la migración 0004 y las consultas del
panel «Administración de la plataforma», con cuentas y métricas creadas a través de la API.

Lo importante, además de que las cifras sean correctas: Grafana sigue sin poder leer emails,
hashes ni el texto de los objetos personales, y ninguna vista cruza cuentas con métricas.
"""

import uuid
from datetime import UTC, datetime

import pytest
from conftest import ALTA, alta, cabecera, consulta
from sqlalchemy import inspect, text
from sqlalchemy.exc import DBAPIError
from test_metricas import LOTES, busqueda, portador, registrar
from test_paneles import TABLEROS, sql_de_grafana

from plataforma import ejemplo, escenarios, paneles

ADMIN = TABLEROS["administracion.json"]
CIFRAS = {p["title"]: p["targets"][0]["rawSql"] for p in ADMIN["panels"]}
CONSULTAS_ADMIN = [pytest.param(sql, id=titulo) for titulo, sql in CIFRAS.items()]
VISTAS_DE_CUENTA = {"cuentas", "sesiones_de_cuenta"}
VISTAS_DE_METRICAS = {"instalaciones", "recepciones", "escenarios"}
DATOS_PERSONALES = {"email", "hash_contrasena", "hash_token", "alias", "descripcion_en"}


def iniciar_sesion(api) -> dict:
    respuesta = api.post("/v1/sesiones", json=ALTA)
    assert respuesta.status_code == 200, respuesta.text
    return respuesta.json()


def refrescar(api, tokens: dict) -> dict:
    respuesta = api.post("/v1/sesiones/refresco", json={"token_refresco": tokens["token_refresco"]})
    assert respuesta.status_code == 200, respuesta.text
    return respuesta.json()


@pytest.fixture
def plataforma_con_datos(api, motor):
    """Dos cuentas (una con dos teléfonos), una sesión caducada, una instalación real con dos
    búsquedas (una de la evaluación) y los datos de ejemplo."""
    telefono_1 = alta(api)
    telefono_2 = refrescar(api, refrescar(api, iniciar_sesion(api)))
    api.delete("/v1/sesiones/actual", headers=cabecera(telefono_1))
    api.put(
        "/v1/cuentas/yo/preferencias",
        headers=cabecera(telefono_2),
        json={
            "velocidad_voz": 0.4,
            "intensidad_haptica": 0.8,
            "guia_sonora": False,
        },
    )
    for alias in ("mis gafas", "llaves de casa"):
        api.put(
            f"/v1/cuentas/yo/vocabulario/{uuid.uuid4()}",
            headers=cabecera(telefono_2),
            json={"alias": alias, "descripcion_en": "black glasses"},
        )
    alta(api, email="luis@example.com")
    # Sesión de hace 40 días que caducó hace 10 (la API no deja crearla: se inserta a mano).
    with motor.begin() as bd:
        cuenta = bd.execute(text("SELECT id FROM cuenta WHERE email = 'luis@example.com'")).scalar()
        bd.execute(
            text(
                "INSERT INTO token_refresco (cuenta_id, familia_id, hash_token, creado, caduca) "
                "VALUES (:c, gen_random_uuid(), repeat('a', 64), now() - interval '40 days', "
                "now() - interval '10 days')"
            ),
            {"c": cuenta},
        )

    movil = portador(registrar(api))
    escenario = escenarios.crear(motor, "V05 · guiado de la app")
    lote = [busqueda(escenario_id=escenario), busqueda(id=str(uuid.uuid4()), resultado="cancelado")]
    respuesta = api.post(LOTES, json={"sesiones": lote}, headers=movil)
    assert respuesta.status_code == 200, respuesta.text
    ejemplo.cargar(motor, busquedas=20, semilla=5)
    yield {"escenario": escenario, "lote": lote}
    ejemplo.borrar(motor)


# --------------------------------------------------------------------------- privacidad


def test_las_vistas_de_administracion_no_exponen_datos_personales(motor):
    insp = inspect(motor)
    for vista in VISTAS_DE_CUENTA | VISTAS_DE_METRICAS | {"almacenamiento"}:
        columnas = {c["name"] for c in insp.get_columns(vista, schema="panel")}
        assert not columnas & DATOS_PERSONALES, vista
    # Ninguna vista mezcla los dos grupos de tablas (AD-16).
    for vista in VISTAS_DE_CUENTA:
        columnas = {c["name"] for c in insp.get_columns(vista, schema="panel")}
        assert not columnas & {"instalacion", "dispositivo_id", "modelo", "escenario"}, vista
    for vista in VISTAS_DE_METRICAS:
        columnas = {c["name"] for c in insp.get_columns(vista, schema="panel")}
        assert not columnas & {"cuenta", "cuenta_id", "sesion"}, vista


def test_grafana_lee_el_estado_de_las_cuentas_pero_no_sus_datos(motor_lector, plataforma_con_datos):
    with motor_lector.connect() as conexion:
        assert conexion.execute(text("SELECT count(*) FROM panel.cuentas")).scalar_one() == 2
        texto = " ".join(
            str(v)
            for vista in VISTAS_DE_CUENTA
            for fila in conexion.execute(text(f"SELECT * FROM panel.{vista}"))
            for v in fila
        )
    for secreto in ("example.com", "argon2", "gafas", "llaves", "glasses"):
        assert secreto not in texto
    for orden in ("SELECT email FROM public.cuenta", "SELECT alias FROM public.objeto_personal"):
        with motor_lector.connect() as conexion, pytest.raises(DBAPIError):
            conexion.execute(text(orden))


# ------------------------------------------------------------------------------ cifras


def test_estado_de_las_sesiones_y_las_cuentas(motor, plataforma_con_datos):
    sesiones = consulta(
        motor,
        "SELECT estado, refrescos, ultima_actividad > now() - interval '15 minutes' "
        "FROM panel.sesiones_de_cuenta ORDER BY estado, refrescos",
    )
    assert sesiones == [
        ("abierta", 0, True),  # luis al darse de alta
        ("abierta", 2, True),  # ana, segundo teléfono, refrescado dos veces
        ("caducada", 0, False),  # luis, hace 40 días
        ("cerrada", 0, True),  # ana, primer teléfono, cerró sesión
    ]
    cuentas = consulta(
        motor,
        "SELECT sesiones_abiertas, con_preferencias, objetos_personales, length(cuenta) "
        "FROM panel.cuentas ORDER BY objetos_personales DESC",
    )
    assert cuentas == [(1, True, 2, 8), (1, False, 0, 8)]


def test_instalaciones_recepciones_y_escenarios(motor, plataforma_con_datos):
    lote = plataforma_con_datos["lote"]
    reales = consulta(
        motor,
        "SELECT busquedas, busquedas_con_escenario, eventos, ultima_recepcion IS NOT NULL "
        "FROM panel.instalaciones WHERE modelo = 'iPhone15,3'",
    )
    assert reales == [(2, 1, sum(len(b.get("eventos", [])) for b in lote), True)]
    retrasos = consulta(
        motor,
        "SELECT retraso_s FROM panel.recepciones WHERE instalacion IN "
        "(SELECT instalacion FROM panel.instalaciones WHERE modelo = 'iPhone15,3')",
    )
    # La búsqueda empezó hace 5 minutos y duró duracion_ms: llegó unos minutos después de acabar.
    for (retraso,) in retrasos:
        assert 0 < float(retraso) < 5 * 60
    assert consulta(
        motor,
        "SELECT nombre, busquedas, encontradas FROM panel.escenarios WHERE id = :e",
        e=plataforma_con_datos["escenario"],
    ) == [("V05 · guiado de la app", 1, 1)]


def test_borrar_las_metricas_quita_la_instalacion_del_panel(api, motor):
    movil = portador(registrar(api))
    assert api.post(LOTES, json={"sesiones": [busqueda()]}, headers=movil).status_code == 200
    assert consulta(motor, "SELECT count(*) FROM panel.instalaciones") == [(1,)]
    assert api.delete("/v1/dispositivos/yo", headers=movil).status_code == 204
    assert consulta(motor, "SELECT count(*) FROM panel.instalaciones") == [(0,)]
    assert consulta(motor, "SELECT count(*) FROM panel.recepciones") == [(0,)]


def test_almacenamiento_lista_las_tablas_y_el_total(motor):
    filas = dict(consulta(motor, "SELECT tabla, bytes FROM panel.almacenamiento"))
    assert {"cuenta", "token_refresco", "dispositivo", "sesion_busqueda", "evento"} <= set(filas)
    assert "alembic_version" not in filas
    total = filas.pop("(base de datos completa)")
    assert total >= sum(filas.values()) > 0


# ------------------------------------------------------------------- consultas del panel


def test_las_cifras_del_panel_de_administracion(motor, motor_lector, plataforma_con_datos):
    instalaciones = consulta(motor, "SELECT count(*) FROM dispositivo")[0][0]
    with motor_lector.connect() as conexion:

        def valor(titulo):
            return conexion.execute(text(sql_de_grafana(CIFRAS[titulo]))).scalar_one()

        assert valor("Cuentas") == 2
        assert valor("Sesiones abiertas") == 2
        assert valor("En uso ahora") == 2
        assert valor("Altas en 7 días") == 2
        assert valor("Instalaciones") == instalaciones >= 2  # la real y las del ejemplo
        assert valor("Búsquedas recibidas") == 22
        assert valor(f"Búsquedas de la evaluación (objetivo {paneles.OBJETIVO_V05})") >= 1
        ahora_ms = datetime.now(UTC).timestamp() * 1000
        assert ahora_ms - 60_000 < valor("Último lote recibido") <= ahora_ms + 1000
        assert valor("Base de datos") > 0


@pytest.mark.parametrize("sql", CONSULTAS_ADMIN)
def test_cada_consulta_de_administracion_devuelve_datos(motor_lector, plataforma_con_datos, sql):
    with motor_lector.connect() as conexion:
        filas = conexion.execute(text(sql_de_grafana(sql))).all()
    assert filas, "el panel se quedaría vacío"
    if len(filas) == 1 and len(filas[0]) == 1:
        assert filas[0][0] is not None


def test_el_panel_de_administracion_no_tiene_variables_de_filtro():
    assert ADMIN["templating"]["list"] == []
    for sql in CIFRAS.values():
        assert "$escenario" not in sql and "$modelo" not in sql and "$version" not in sql
    assert ADMIN["uid"] == "tfg-administracion"
