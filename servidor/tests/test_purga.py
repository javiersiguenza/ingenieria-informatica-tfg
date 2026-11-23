# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Purga de las métricas al cerrar la evaluación (S09) contra un PostgreSQL real."""

import csv
import io

import pytest
from conftest import alta, api_con, cabecera, consulta
from test_metricas import IPHONE, LOTES, busqueda, enviar, portador, registrar

from plataforma import escenarios, purga


@pytest.fixture
def con_metricas(api, motor):
    """Dos instalaciones con búsquedas, una cuenta y un escenario."""
    escenario = escenarios.crear(motor, "gafas sobre la mesa")
    moviles = [portador(registrar(api)) for _ in range(2)]
    for movil in moviles:
        latencia = {"tipo": "latencia", "t_ms": 0, "datos": {"etapa": "total", "p95_ms": 90}}
        buena = busqueda(
            escenario_id=escenario, resultado="encontrado", duracion_ms=4000, eventos=[latencia]
        )
        assert enviar(api, movil, buena, busqueda()).status_code == 200
    return moviles, alta(api)


def test_purgar_borra_todas_las_metricas_y_nada_mas(api, motor, con_metricas):
    moviles, tokens = con_metricas
    assert purga.purgar(motor)["dispositivo"] == 2
    assert purga.contar(motor) == {"dispositivo": 0, "sesion_busqueda": 0, "evento": 0}
    assert consulta(motor, "SELECT count(*) FROM panel.busquedas")[0][0] == 0
    # Cuentas, sesiones y escenarios siguen; los tokens de dispositivo dejan de valer.
    assert api.get("/v1/cuentas/yo/preferencias", headers=cabecera(tokens)).status_code == 200
    assert escenarios.listar(motor)
    assert enviar(api, moviles[0], busqueda()).status_code == 401


def test_purgar_no_vacia_otras_tablas_que_dependan_de_estas(motor, con_metricas):
    with motor.begin() as bd:
        bd.exec_driver_sql("CREATE TABLE ajena (id uuid REFERENCES sesion_busqueda(id))")
    try:
        with pytest.raises(Exception, match="ajena"):
            purga.purgar(motor)
        assert purga.contar(motor)["sesion_busqueda"] == 4
    finally:
        with motor.begin() as bd:
            bd.exec_driver_sql("DROP TABLE ajena")


def test_los_agregados_no_llevan_identificadores_objetos_ni_fechas(motor, con_metricas):
    salida = io.StringIO()
    purga.agregar(motor, salida)
    filas = list(csv.DictReader(io.StringIO(salida.getvalue())))
    assert {f["medida"] for f in filas} == {"busquedas", "latencia_p95_ms"}
    una = next(f for f in filas if f["escenario"] == "gafas sobre la mesa")
    assert una["detalle"] == "encontrado" and una["n"] == "2" and float(una["media"]) == 4000
    ids = [str(f[0]) for t in purga.TABLAS[:2] for f in consulta(motor, f"SELECT id FROM {t}")]
    for dato in [*ids, "glasses", IPHONE["modelo"], "2026-"]:
        assert dato not in salida.getvalue()


def test_la_consola_no_borra_sin_confirmar(motor, con_metricas, monkeypatch, capsys):
    monkeypatch.setenv("BD_URL", motor.url.render_as_string(hide_password=False))
    assert purga.main(["purgar"]) == 1
    assert purga.contar(motor)["dispositivo"] == 2
    assert purga.main(["contar"]) == 0 and "dispositivo\t2" in capsys.readouterr().out
    assert purga.main(["purgar", "--confirmar"]) == 0
    assert purga.contar(motor)["dispositivo"] == 0


def test_con_la_recepcion_cerrada_no_entra_nada_pero_se_puede_suprimir(
    api, motor, motor_api, ajustes, con_metricas
):
    moviles, _ = con_metricas
    with api_con(motor_api, ajustes, metricas_cerradas=True) as cerrada:
        alta_ = cerrada.post("/v1/dispositivos", json=IPHONE)
        lote = cerrada.post(LOTES, json={"sesiones": [busqueda()]}, headers=moviles[0])
        for respuesta in (alta_, lote):
            assert respuesta.status_code == 503
            assert respuesta.json()["codigo"] == "metricas_cerradas"
        assert purga.contar(motor)["sesion_busqueda"] == 4
        assert cerrada.delete("/v1/dispositivos/yo", headers=moviles[0]).status_code == 204
        assert cerrada.get("/v1/salud").status_code == 200
    assert purga.contar(motor)["dispositivo"] == 1


def test_la_api_no_puede_purgar(motor_api, con_metricas):
    with pytest.raises(Exception, match="permission denied|permiso denegado"):
        purga.purgar(motor_api)
