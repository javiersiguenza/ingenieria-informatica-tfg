# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Pruebas de la API de métricas (S03 y S08; RF-10, RNF-10, RNF-12) contra un PostgreSQL real."""

import copy
import json
import uuid
from datetime import UTC, datetime, timedelta

import pytest
from conftest import alta, api_con, cabecera, consulta

from plataforma import escenarios, metricas, seguridad

IPHONE = {"modelo": "iPhone15,3", "version_app": "1.0 (12)"}
LOTES = "/v1/metricas/lotes"


def registrar(api, **cambios) -> dict:
    respuesta = api.post("/v1/dispositivos", json=IPHONE | cambios)
    assert respuesta.status_code == 201, respuesta.text
    return respuesta.json()


def portador(registro: dict) -> dict:
    return {"Authorization": f"Bearer {registro['token_dispositivo']}"}


@pytest.fixture
def movil(api) -> dict:
    return portador(registrar(api))


def busqueda(**cambios) -> dict:
    """Una búsqueda válida y completa, como la enviaría la app."""
    return {
        "id": str(uuid.uuid4()),
        "inicio": (datetime.now(UTC) - timedelta(minutes=5)).isoformat(),
        "objeto_en": "glasses",
        "origen_vector": "diccionario",
        "resultado": "encontrado",
        "duracion_ms": 18400,
        "fps_medio": 28.5,
        "eventos": [
            {"tipo": "deteccion", "t_ms": 2100, "datos": {"confianza": 0.71, "distancia_m": 1.8}},
            {"tipo": "aviso", "t_ms": 5200, "datos": {"nivel": "peligro", "clase": "mesa"}},
            {"tipo": "latencia", "t_ms": 18400, "datos": {"etapa": "detector", "p50_ms": 13.1}},
        ],
    } | cambios


def enviar(api, quien: dict, *sesiones: dict):
    return api.post(LOTES, json={"sesiones": list(sesiones)}, headers=quien)


# ---------------------------------------------------------------------------- dispositivos


def test_registrar_un_dispositivo_no_exige_cuenta_y_solo_guarda_el_hash(api, motor):
    respuesta = api.post("/v1/dispositivos", json=IPHONE)
    assert respuesta.status_code == 201
    assert respuesta.headers["cache-control"] == "no-store"
    registro = respuesta.json()
    assert set(registro) == {"dispositivo_id", "token_dispositivo"}
    assert len(registro["token_dispositivo"]) >= 43  # 256 bits en base64 para URL

    filas = consulta(motor, "SELECT id::text, hash_token, modelo, version_app FROM dispositivo")
    assert filas == [
        (
            registro["dispositivo_id"],
            seguridad.hash_de_token(registro["token_dispositivo"]),
            "iPhone15,3",
            "1.0 (12)",
        )
    ]
    assert registro["token_dispositivo"] not in str(filas)


def test_cada_registro_es_una_instalacion_distinta(api):
    uno, otro = registrar(api), registrar(api)
    assert uno["dispositivo_id"] != otro["dispositivo_id"]
    assert uno["token_dispositivo"] != otro["token_dispositivo"]


@pytest.mark.parametrize(
    "cuerpo",
    [
        {"modelo": "", "version_app": "1.0"},
        {"modelo": "iPhone de Ana García", "version_app": "1.0"},  # el nombre del teléfono, no
        {"modelo": "i" * 33, "version_app": "1.0"},
        {"modelo": "iPhone15,3", "version_app": "1.0\n"},
        {"modelo": "iPhone15,3"},
        IPHONE | {"email": "ana@example.com"},
        IPHONE | {"idfv": "6F9619FF-8B86-D011-B42D-00C04FC964FF"},
    ],
)
def test_registro_no_valido(api, motor, cuerpo):
    assert api.post("/v1/dispositivos", json=cuerpo).status_code == 422
    assert consulta(motor, "SELECT count(*) FROM dispositivo") == [(0,)]


def test_limite_de_registros_por_ip(motor_api, api, motor, ajustes):
    limitada = api_con(motor_api, ajustes, dispositivos_por_hora=2)
    registrar(limitada)
    registrar(limitada)
    tercero = limitada.post("/v1/dispositivos", json=IPHONE)
    assert tercero.status_code == 429
    assert 1 <= int(tercero.headers["retry-after"]) <= 3600
    assert consulta(motor, "SELECT count(*) FROM dispositivo") == [(2,)]


# --------------------------------------------------------------------------- autenticación


@pytest.mark.parametrize(
    ("metodo", "ruta"),
    [("post", LOTES), ("get", "/v1/escenarios"), ("delete", "/v1/dispositivos/yo")],
)
def test_las_metricas_exigen_token_de_dispositivo(api, motor, metodo, ruta):
    registrar(api)  # hay una instalación que no debe poder borrarse sin su token
    cuerpo = None if metodo == "delete" else {"sesiones": [busqueda()]}
    for cabeceras in ({}, {"Authorization": "Bearer inventado"}, {"Authorization": "Basic YTpi"}):
        respuesta = api.request(metodo, ruta, json=cuerpo, headers=cabeceras)
        assert respuesta.status_code == 401
        assert respuesta.json()["codigo"] == "no_autenticado"
    largo = {"Authorization": "Bearer " + "x" * 5000}
    assert api.request(metodo, ruta, json=cuerpo, headers=largo).status_code == 401
    assert consulta(motor, "SELECT count(*) FROM sesion_busqueda") == [(0,)]
    assert consulta(motor, "SELECT count(*) FROM dispositivo") == [(1,)]


def test_un_token_de_acceso_de_una_cuenta_no_sirve_para_enviar_metricas(api):
    assert enviar(api, cabecera(alta(api)), busqueda()).status_code == 401


# ---------------------------------------------------------------------------------- lotes


def test_enviar_un_lote_guarda_las_busquedas_y_sus_eventos(api, movil, motor):
    primera, segunda = busqueda(), busqueda(resultado="cancelado", eventos=[], fps_medio=None)
    respuesta = enviar(api, movil, primera, segunda)
    assert respuesta.status_code == 200
    assert respuesta.json() == {"aceptadas": 2, "repetidas": 0}

    sesiones = consulta(
        motor,
        "SELECT id::text, objeto_en, origen_vector, resultado, duracion_ms, fps_medio, "
        "       escenario_id FROM sesion_busqueda ORDER BY resultado DESC",
    )
    assert sesiones == [
        (primera["id"], "glasses", "diccionario", "encontrado", 18400, 28.5, None),
        (segunda["id"], "glasses", "diccionario", "cancelado", 18400, None, None),
    ]
    eventos = consulta(motor, "SELECT sesion_id::text, tipo, t_ms, datos FROM evento ORDER BY t_ms")
    assert eventos == [
        (primera["id"], e["tipo"], e["t_ms"], e["datos"]) for e in primera["eventos"]
    ]
    # La fecha de inicio se guarda como instante, venga en la zona que venga.
    (inicio,) = consulta(
        motor, "SELECT inicio FROM sesion_busqueda WHERE id = :i", i=primera["id"]
    )[0]
    assert inicio == datetime.fromisoformat(primera["inicio"])


def test_las_busquedas_quedan_a_nombre_del_dispositivo_que_las_envia(api, motor):
    uno, otro = registrar(api), registrar(api)
    enviar(api, portador(uno), busqueda())
    enviar(api, portador(otro), busqueda(), busqueda())
    filas = consulta(
        motor,
        "SELECT dispositivo_id::text, count(*) FROM sesion_busqueda GROUP BY 1 ORDER BY 2",
    )
    assert filas == [(uno["dispositivo_id"], 1), (otro["dispositivo_id"], 2)]


def test_reenviar_un_lote_no_duplica_nada(api, movil, motor):
    ya_enviada, nueva = busqueda(), busqueda()
    assert enviar(api, movil, ya_enviada).json() == {"aceptadas": 1, "repetidas": 0}
    # La respuesta se perdió y la app reenvía la búsqueda junto con otra nueva.
    assert enviar(api, movil, ya_enviada, nueva).json() == {"aceptadas": 1, "repetidas": 1}
    assert enviar(api, movil, ya_enviada, nueva).json() == {"aceptadas": 0, "repetidas": 2}
    assert consulta(motor, "SELECT count(*) FROM sesion_busqueda") == [(2,)]
    assert consulta(motor, "SELECT count(*) FROM evento") == [(6,)]


def test_otro_dispositivo_no_puede_pisar_una_busqueda_ajena(api, movil, motor):
    original = busqueda()
    enviar(api, movil, original)
    intruso = portador(registrar(api))
    pisada = copy.deepcopy(original) | {"resultado": "tiempo", "duracion_ms": 1}
    assert enviar(api, intruso, pisada).json() == {"aceptadas": 0, "repetidas": 1}
    assert consulta(motor, "SELECT resultado, duracion_ms FROM sesion_busqueda") == [
        ("encontrado", 18400)
    ]
    assert consulta(motor, "SELECT count(*) FROM evento") == [(3,)]


def test_lo_buscado_solo_se_admite_si_es_del_diccionario(api, movil, motor):
    # Texto libre del usuario: nunca debe llegar, y si llega se rechaza el lote entero.
    for origen in ("codificador", "personal"):
        rechazo = enviar(api, movil, busqueda(objeto_en="insulin pen", origen_vector=origen))
        assert rechazo.status_code == 422
    assert consulta(motor, "SELECT count(*) FROM sesion_busqueda") == [(0,)]
    # Sin el texto sí se guarda: la búsqueda cuenta, lo buscado no sale del teléfono.
    sin_texto = busqueda(origen_vector="codificador")
    del sin_texto["objeto_en"]
    assert (
        enviar(api, movil, sin_texto, busqueda(objeto_en=None, origen_vector="personal")).json()[
            "aceptadas"
        ]
        == 2
    )
    assert consulta(motor, "SELECT DISTINCT objeto_en FROM sesion_busqueda") == [(None,)]


def test_los_errores_de_validacion_no_repiten_lo_enviado(api, movil):
    respuesta = enviar(api, movil, busqueda(objeto_en="My Insulin Pen!", origen_vector="personal"))
    assert respuesta.status_code == 422
    assert respuesta.json()["codigo"] == "datos_invalidos"
    assert "nsulin" not in respuesta.text
    assert {c["campo"] for c in respuesta.json()["campos"]} == {"sesiones.0.objeto_en"}


@pytest.mark.parametrize(
    "cambios",
    [
        {"id": "no-es-un-uuid"},
        {"inicio": "2026-11-12T10:00:00"},  # sin zona horaria
        {"inicio": "2019-01-01T10:00:00Z"},
        {"inicio": (datetime.now(UTC) + timedelta(days=3)).isoformat()},
        {"objeto_en": "Glasses"},
        {"objeto_en": "g" * 41},
        {"origen_vector": "nube"},
        {"resultado": "abandonado"},
        {"duracion_ms": -1},
        {"duracion_ms": 12.5},
        {"duracion_ms": metricas.UN_DIA_MS + 1},
        {"fps_medio": 241},
        {"escenario_id": 0},
        {"escenario_id": "gafas sobre la mesa"},
        {"ubicacion": {"lat": 40.4, "lon": -3.7}},
        {"imagen": "aGVsbG8="},
        {"transcripcion": "busca mis pastillas"},
        {"dispositivo_id": str(uuid.uuid4())},  # el dispositivo sale del token, no del cuerpo
        {"eventos": [{"tipo": "ubicacion", "t_ms": 0, "datos": {}}]},
        {"eventos": [{"tipo": "aviso", "t_ms": -1, "datos": {}}]},
        {"eventos": [{"tipo": "aviso", "t_ms": 0, "datos": {}, "nota": "x"}]},
        {"eventos": [{"tipo": "aviso", "t_ms": 0, "datos": {"texto": "frase con espacios"}}]},
        {"eventos": [{"tipo": "aviso", "t_ms": 0, "datos": {"clase": "Mesa"}}]},
        {"eventos": [{"tipo": "aviso", "t_ms": 0, "datos": {"Clave": 1}}]},
        {"eventos": [{"tipo": "aviso", "t_ms": 0, "datos": {"anidado": {"a": 1}}}]},
        {"eventos": [{"tipo": "aviso", "t_ms": 0, "datos": {"lista": [1, 2]}}]},
        {"eventos": [{"tipo": "aviso", "t_ms": 0, "datos": {"nulo": None}}]},
        {"eventos": [{"tipo": "aviso", "t_ms": 0, "datos": {"x": 1e13}}]},
        {"eventos": [{"tipo": "aviso", "t_ms": 0, "datos": {f"k{i}": i for i in range(17)}}]},
        {"eventos": [{"tipo": "aviso", "t_ms": 0, "datos": "peligro"}]},
    ],
)
def test_busquedas_no_validas(api, movil, motor, cambios):
    # Una búsqueda mala invalida el lote entero: la buena que la acompaña tampoco se guarda.
    respuesta = enviar(api, movil, busqueda(), busqueda(**cambios))
    assert respuesta.status_code == 422, respuesta.text
    assert respuesta.json()["codigo"] == "datos_invalidos"
    assert consulta(motor, "SELECT count(*) FROM sesion_busqueda") == [(0,)]


def test_numeros_no_finitos_en_los_datos(api, movil, motor):
    # NaN e Infinity no son JSON válido, pero el analizador de Python los acepta.
    cuerpo = json.dumps({"sesiones": [busqueda(eventos=[])]}).replace(
        '"eventos": []', '"eventos": [{"tipo": "aviso", "t_ms": 0, "datos": {"x": NaN}}]'
    )
    cabeceras = movil | {"Content-Type": "application/json"}
    assert api.post(LOTES, content=cuerpo, headers=cabeceras).status_code == 422
    assert consulta(motor, "SELECT count(*) FROM sesion_busqueda") == [(0,)]


def test_lo_que_acepta_la_api_lo_acepta_la_base_de_datos(api, movil, motor):
    """Valores en el borde de cada regla: si la API y los CHECK discreparan, daría un 500."""
    limite = {
        "tipo": "verificacion",
        "t_ms": metricas.UN_DIA_MS,
        "datos": {"a": True, "z" * 32: "c" * 32, "n": -1e12, "cero": 0, "k_9": 0.000001}
        | {f"k{i}": i for i in range(11)},
    }
    assert len(limite["datos"]) == metricas.MAX_CLAVES_DE_DATOS
    extrema = busqueda(
        objeto_en="a" * 40,
        duracion_ms=metricas.UN_DIA_MS,
        fps_medio=240,
        inicio="2026-01-01T01:00:00+01:00",
        eventos=[limite] * metricas.MAX_EVENTOS_POR_SESION,
    )
    minima = busqueda(objeto_en="3-d", duracion_ms=0, fps_medio=0, eventos=[])
    assert enviar(api, movil, extrema, minima).json() == {"aceptadas": 2, "repetidas": 0}
    assert consulta(motor, "SELECT count(*) FROM evento") == [(metricas.MAX_EVENTOS_POR_SESION,)]
    (datos,) = consulta(motor, "SELECT datos FROM evento LIMIT 1")[0]
    assert datos["a"] is True and datos["cero"] == 0  # los booleanos no se guardan como números


def test_tamano_maximo_del_lote(api, movil, motor):
    assert enviar(api, movil).status_code == 422  # vacío
    demasiadas = [busqueda(eventos=[]) for _ in range(metricas.MAX_SESIONES_POR_LOTE + 1)]
    assert enviar(api, movil, *demasiadas).status_code == 422
    evento = {"tipo": "aviso", "t_ms": 0, "datos": {}}
    larga = busqueda(eventos=[evento] * (metricas.MAX_EVENTOS_POR_SESION + 1))
    assert enviar(api, movil, larga).status_code == 422
    assert consulta(motor, "SELECT count(*) FROM sesion_busqueda") == [(0,)]
    assert (
        enviar(api, movil, *demasiadas[:-1]).json()["aceptadas"] == metricas.MAX_SESIONES_POR_LOTE
    )


def test_una_busqueda_repetida_dentro_del_lote_se_rechaza(api, movil, motor):
    repetida = busqueda()
    assert enviar(api, movil, repetida, repetida).status_code == 422
    assert consulta(motor, "SELECT count(*) FROM evento") == [(0,)]


def test_limite_de_lotes_por_dispositivo(motor_api, api, motor, ajustes):
    limitada = api_con(motor_api, ajustes, lotes_por_minuto=2)
    insistente, otro = portador(registrar(limitada)), portador(registrar(limitada))
    for _ in range(2):
        assert enviar(limitada, insistente, busqueda()).status_code == 200
    tercero = enviar(limitada, insistente, busqueda())
    assert tercero.status_code == 429
    assert 1 <= int(tercero.headers["retry-after"]) <= 60
    assert enviar(limitada, otro, busqueda()).status_code == 200  # el límite es por instalación
    assert consulta(motor, "SELECT count(*) FROM sesion_busqueda") == [(3,)]


# ------------------------------------------------------------------------------ escenarios


def test_escenarios_los_crea_el_supervisor_y_la_app_los_lista(api, movil, motor):
    assert api.get("/v1/escenarios", headers=movil).json() == []
    mesa = escenarios.crear(motor, " gafas sobre la mesa ")
    sofa = escenarios.crear(motor, "mando en el sofá")
    assert escenarios.listar(motor) == [(mesa, "gafas sobre la mesa"), (sofa, "mando en el sofá")]
    assert api.get("/v1/escenarios", headers=movil).json() == [
        {"id": mesa, "nombre": "gafas sobre la mesa"},
        {"id": sofa, "nombre": "mando en el sofá"},
    ]
    for malo in ("gafas sobre la mesa", "   ", "x" * 121):
        with pytest.raises(ValueError):
            escenarios.crear(motor, malo)
    # La API no ofrece ninguna forma de crearlos.
    assert api.post("/v1/escenarios", json={"nombre": "otro"}, headers=movil).status_code == 405


def test_una_busqueda_etiquetada_con_su_escenario_llega_al_panel(api, movil, motor):
    mesa = escenarios.crear(motor, "gafas sobre la mesa")
    assert enviar(api, movil, busqueda(escenario_id=mesa)).json()["aceptadas"] == 1
    assert consulta(motor, "SELECT escenario, objeto_en, modelo FROM panel.sesiones") == [
        ("gafas sobre la mesa", "glasses", "iPhone15,3")
    ]
    assert consulta(motor, "SELECT count(*), min(escenario_id) FROM panel.eventos") == [(3, mesa)]


def test_un_escenario_que_no_existe_rechaza_el_lote_entero(api, movil, motor):
    respuesta = enviar(api, movil, busqueda(), busqueda(escenario_id=999))
    assert respuesta.status_code == 422
    assert respuesta.json()["codigo"] == "escenario_desconocido"
    assert consulta(motor, "SELECT count(*) FROM sesion_busqueda") == [(0,)]


# ------------------------------------------------------------- supresión de las métricas (S08)

SUPRIMIR = "/v1/dispositivos/yo"


def test_suprimir_borra_el_dispositivo_sus_busquedas_y_sus_eventos(api, movil, motor):
    assert enviar(api, movil, busqueda(), busqueda(eventos=[])).status_code == 200
    assert consulta(motor, "SELECT count(*) FROM evento") == [(3,)]

    respuesta = api.delete(SUPRIMIR, headers=movil)
    assert respuesta.status_code == 204
    assert respuesta.content == b""
    for tabla in ("dispositivo", "sesion_busqueda", "evento"):
        assert consulta(motor, f"SELECT count(*) FROM {tabla}") == [(0,)]


def test_suprimir_no_toca_las_metricas_de_otras_instalaciones(api, movil, motor):
    otro = registrar(api)
    enviar(api, movil, busqueda())
    ajena = busqueda()
    enviar(api, portador(otro), ajena)

    assert api.delete(SUPRIMIR, headers=movil).status_code == 204
    assert consulta(motor, "SELECT id::text FROM dispositivo") == [(otro["dispositivo_id"],)]
    assert consulta(motor, "SELECT id::text FROM sesion_busqueda") == [(ajena["id"],)]
    assert consulta(motor, "SELECT count(*) FROM evento") == [(3,)]
    assert enviar(api, portador(otro), busqueda()).status_code == 200  # el otro sigue igual


def test_tras_suprimir_el_token_deja_de_valer(api, movil, motor):
    enviar(api, movil, busqueda())
    assert api.delete(SUPRIMIR, headers=movil).status_code == 204

    assert enviar(api, movil, busqueda()).status_code == 401
    assert api.get("/v1/escenarios", headers=movil).status_code == 401
    assert api.delete(SUPRIMIR, headers=movil).status_code == 401  # ya no hay nada que borrar
    assert consulta(motor, "SELECT count(*) FROM sesion_busqueda") == [(0,)]


def test_suprimir_sin_haber_enviado_nada(api, movil, motor):
    assert api.delete(SUPRIMIR, headers=movil).status_code == 204
    assert consulta(motor, "SELECT count(*) FROM dispositivo") == [(0,)]


def test_lo_suprimido_desaparece_de_los_paneles(api, movil, motor):
    escenarios.crear(motor, "salon_mesa")
    enviar(api, movil, busqueda(escenario_id=1))
    assert consulta(motor, "SELECT count(*) FROM panel.sesiones") == [(1,)]
    assert consulta(motor, "SELECT count(*) FROM panel.eventos") == [(3,)]

    assert api.delete(SUPRIMIR, headers=movil).status_code == 204
    assert consulta(motor, "SELECT count(*) FROM panel.sesiones") == [(0,)]
    assert consulta(motor, "SELECT count(*) FROM panel.eventos") == [(0,)]
    assert consulta(motor, "SELECT nombre FROM escenario") == [("salon_mesa",)]  # no es suyo


def test_tras_suprimir_la_app_puede_registrarse_de_nuevo_como_otra_instalacion(api, movil, motor):
    antes = consulta(motor, "SELECT id FROM dispositivo")
    api.delete(SUPRIMIR, headers=movil)
    nuevo = registrar(api)
    assert enviar(api, portador(nuevo), busqueda()).status_code == 200
    assert consulta(motor, "SELECT id FROM dispositivo") != antes
    assert consulta(motor, "SELECT count(*) FROM sesion_busqueda") == [(1,)]


def test_un_token_de_acceso_de_una_cuenta_no_sirve_para_suprimir_metricas(api, movil, motor):
    enviar(api, movil, busqueda())
    assert api.delete(SUPRIMIR, headers=cabecera(alta(api))).status_code == 401
    assert consulta(motor, "SELECT count(*) FROM sesion_busqueda") == [(1,)]


# ----------------------------------------------------- separación entre cuenta y métricas


def test_borrar_la_cuenta_no_toca_las_metricas_y_viceversa(api, movil, motor):
    tokens = alta(api)
    enviar(api, movil, busqueda())
    assert api.delete("/v1/cuentas/yo", headers=cabecera(tokens)).status_code == 204
    assert consulta(motor, "SELECT count(*) FROM dispositivo") == [(1,)]
    assert consulta(motor, "SELECT count(*) FROM sesion_busqueda") == [(1,)]
    assert consulta(motor, "SELECT count(*) FROM evento") == [(3,)]

    otra = alta(api, email="luis@example.com")
    api.put("/v1/cuentas/yo/preferencias", json={}, headers=cabecera(otra))
    assert api.delete(SUPRIMIR, headers=movil).status_code == 204
    assert consulta(motor, "SELECT count(*) FROM cuenta") == [(1,)]
    assert api.get("/v1/cuentas/yo/preferencias", headers=cabecera(otra)).status_code == 200


def test_las_respuestas_de_metricas_no_dicen_nada_de_cuentas(api, movil):
    alta(api)
    textos = [
        enviar(api, movil, busqueda()).text,
        api.get("/v1/escenarios", headers=movil).text,
        api.post("/v1/dispositivos", json=IPHONE).text,
    ]
    assert not any("example.com" in t or "cuenta" in t for t in textos)
