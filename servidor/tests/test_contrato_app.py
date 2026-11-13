# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Contrato entre la app y la plataforma (D12; RF-10, RF-11).

`contrato/lote_de_la_app.json` es el lote que genera el código de la app para una búsqueda de
ejemplo: la prueba ContratoTests del paquete Swift (Tests/DatosTests) falla si la app deja de
producir exactamente ese fichero. Aquí se envía tal cual a la API y se lee con las vistas de los
paneles. Así, si la app cambia una clave de los datos de un evento, o una vista deja de leerla, una
de las dos pruebas falla aunque cada parte siga pasando las suyas.
"""

import json
from pathlib import Path

import pytest
from conftest import consulta

LOTE = Path(__file__).parent / "contrato" / "lote_de_la_app.json"
ETAPAS = "arbitro codificador detector filtros fusion obstaculos preparacion total".split()


@pytest.fixture
def enviado(api) -> dict:
    """El lote de la app, ya aceptado por la API con una instalación recién registrada."""
    registro = api.post("/v1/dispositivos", json={"modelo": "iPhone15,3", "version_app": "1.0 (1)"})
    assert registro.status_code == 201, registro.text
    quien = {"Authorization": f"Bearer {registro.json()['token_dispositivo']}"}
    respuesta = api.post(
        "/v1/metricas/lotes",
        content=LOTE.read_bytes(),
        headers=quien | {"Content-Type": "application/json"},
    )
    assert respuesta.status_code == 200, respuesta.text
    assert respuesta.json() == {"aceptadas": 1, "repetidas": 0}
    return {"quien": quien, "lote": json.loads(LOTE.read_text(encoding="utf-8"))}


def test_la_api_admite_el_lote_de_la_app_y_reenviarlo_no_duplica(api, enviado):
    otra_vez = api.post("/v1/metricas/lotes", json=enviado["lote"], headers=enviado["quien"])
    assert otra_vez.json() == {"aceptadas": 0, "repetidas": 1}


def test_el_lote_no_lleva_nada_fuera_de_la_lista_cerrada(enviado):
    (busqueda,) = enviado["lote"]["sesiones"]
    assert set(busqueda) == {
        "id",
        "inicio",
        "objeto_en",
        "origen_vector",
        "resultado",
        "duracion_ms",
        "fps_medio",
        "eventos",
    }
    assert all(set(e) == {"tipo", "t_ms", "datos"} for e in busqueda["eventos"])
    assert len(busqueda["eventos"]) <= 500


def test_la_busqueda_se_ve_en_el_panel_de_resultados(motor, enviado):
    assert consulta(
        motor,
        "SELECT modelo, escenario, objeto_en, origen_vector, resultado, duracion_ms, fps_medio, "
        "localizado_ms, avisos, avisos_peligro, perdidas FROM panel.busquedas",
    ) == [
        (
            "iPhone15,3",
            "(sin escenario)",
            "glasses",
            "diccionario",
            "encontrado",
            18400,
            1.4,
            2100,
            2,
            1,
            1,
        )
    ]


def test_las_latencias_de_cada_etapa_llegan_a_la_vista(motor, enviado):
    filas = consulta(
        motor,
        "SELECT etapa, fotogramas, media_ms, p50_ms, p95_ms, max_ms FROM panel.latencias "
        "ORDER BY etapa",
    )
    assert [f[0] for f in filas] == ETAPAS
    # Ninguna clave se pierde por el camino: todas las columnas tienen valor en todas las etapas.
    assert all(None not in f for f in filas)
    total = dict(zip(ETAPAS, filas, strict=True))["total"]
    assert total[1] == 25  # fotogramas medidos
    assert total[4] == 56  # percentil 95 del fotograma a la señal (ms): el que se compara con 200
    assert total[2] <= total[4] <= total[5]


def test_los_hitos_los_avisos_y_el_filtro_de_tamano_llegan_a_sus_vistas(motor, enviado):
    assert consulta(
        motor, "SELECT t_ms, hito, confianza, distancia_m FROM panel.detecciones ORDER BY t_ms"
    ) == [
        (2100, "localizado", 0.71, 1.8),
        (6000, "perdido", None, None),
        (8000, "recuperado", 0.69, 0.9),
        (12000, "alcance", 0.83, 0.25),
    ]
    assert consulta(
        motor, "SELECT t_ms, nivel, clase, distancia_m FROM panel.avisos ORDER BY t_ms"
    ) == [(500, "precaucion", "mesa", 0.82), (9000, "peligro", "pared", 0.31)]
    assert consulta(
        motor, "SELECT t_ms, metodo, veredicto FROM panel.verificaciones ORDER BY t_ms"
    ) == [
        (100, "tamano", "rechazado"),
        (2100, "tamano", "aceptado"),
        (8000, "tamano", "aceptado"),
        (12000, "tamano", "aceptado"),
    ]
    # Lo que las vistas no extraen sigue en el evento: el tamaño de la racha de rechazos.
    assert consulta(
        motor,
        "SELECT datos FROM panel.eventos WHERE tipo = 'verificacion' AND t_ms = 100",
    )[0][0] == {
        "metodo": "tamano",
        "veredicto": "rechazado",
        "fotogramas": 6,
        "candidatos": 6,
        "episodio_ms": 500,
    }
