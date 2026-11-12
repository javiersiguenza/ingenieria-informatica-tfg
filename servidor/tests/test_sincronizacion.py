# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Pruebas de la sincronización de la cuenta (S03; RF-19, RF-15): preferencias y vocabulario."""

import uuid

import pytest
from conftest import alta, cabecera, consulta

from plataforma import sincronizacion

PREFERENCIAS = "/v1/cuentas/yo/preferencias"
VOCABULARIO = "/v1/cuentas/yo/vocabulario"
GAFAS = {"alias": "mis gafas", "descripcion_en": "black glasses"}


@pytest.fixture
def ana(api) -> dict:
    return cabecera(alta(api))


@pytest.fixture
def luis(api) -> dict:
    return cabecera(alta(api, email="luis@example.com"))


def guardar(api, quien: dict, datos: dict = GAFAS, objeto_id: str | None = None):
    return api.put(f"{VOCABULARIO}/{objeto_id or uuid.uuid4()}", json=datos, headers=quien)


# ------------------------------------------------------------------------- autenticación


@pytest.mark.parametrize(
    ("metodo", "ruta"),
    [
        ("get", PREFERENCIAS),
        ("put", PREFERENCIAS),
        ("get", VOCABULARIO),
        ("put", f"{VOCABULARIO}/{uuid.uuid4()}"),
        ("delete", f"{VOCABULARIO}/{uuid.uuid4()}"),
    ],
)
def test_todas_las_rutas_exigen_token_de_acceso(api, metodo, ruta):
    for cabeceras in ({}, {"Authorization": "Bearer no-es-un-token"}):
        respuesta = api.request(metodo, ruta, headers=cabeceras)
        assert respuesta.status_code == 401
        assert respuesta.json()["codigo"] == "no_autenticado"


def test_un_token_de_dispositivo_no_abre_la_cuenta(api):
    registro = api.post("/v1/dispositivos", json={"modelo": "iPhone15,3", "version_app": "1.0"})
    token = registro.json()["token_dispositivo"]
    respuesta = api.get(PREFERENCIAS, headers={"Authorization": f"Bearer {token}"})
    assert respuesta.status_code == 401


# --------------------------------------------------------------------------- preferencias


def test_sin_guardar_nada_se_leen_los_valores_de_fabrica(api, ana, motor):
    assert api.get(PREFERENCIAS, headers=ana).json() == {
        "velocidad_voz": 0.5,
        "intensidad_haptica": 1.0,
        "guia_sonora": True,
        "actualizada": None,
    }
    # Leer no crea la fila, y los valores de fábrica coinciden con los de la tabla.
    assert consulta(motor, "SELECT count(*) FROM preferencias") == [(0,)]
    por_defecto = consulta(
        motor,
        "INSERT INTO preferencias (cuenta_id) SELECT id FROM cuenta "
        "RETURNING velocidad_voz, intensidad_haptica, guia_sonora",
    )
    assert por_defecto == [
        (
            sincronizacion.VELOCIDAD_VOZ,
            sincronizacion.INTENSIDAD_HAPTICA,
            sincronizacion.GUIA_SONORA,
        )
    ]


def test_guardar_y_leer_preferencias(api, ana):
    nuevas = {"velocidad_voz": 0.75, "intensidad_haptica": 0.25, "guia_sonora": False}
    guardadas = api.put(PREFERENCIAS, json=nuevas, headers=ana)
    assert guardadas.status_code == 200
    assert guardadas.json() | nuevas == guardadas.json()
    assert guardadas.json()["actualizada"] is not None
    assert api.get(PREFERENCIAS, headers=ana).json() == guardadas.json()

    # Un segundo guardado sustituye al primero (una sola fila por cuenta) y mueve la fecha.
    otras = {"velocidad_voz": 0.0, "intensidad_haptica": 1.0, "guia_sonora": True}
    segunda = api.put(PREFERENCIAS, json=otras, headers=ana).json()
    assert segunda | otras == segunda
    assert segunda["actualizada"] > guardadas.json()["actualizada"]


def test_las_preferencias_son_de_cada_cuenta(api, ana, luis, motor):
    api.put(
        PREFERENCIAS,
        json={"velocidad_voz": 0.9, "intensidad_haptica": 0.1, "guia_sonora": False},
        headers=ana,
    )
    assert api.get(PREFERENCIAS, headers=luis).json()["actualizada"] is None
    assert consulta(motor, "SELECT count(*) FROM preferencias") == [(1,)]


@pytest.mark.parametrize(
    "cuerpo",
    [
        {"velocidad_voz": 1.01, "intensidad_haptica": 1, "guia_sonora": True},
        {"velocidad_voz": 0.5, "intensidad_haptica": -0.1, "guia_sonora": True},
        {"velocidad_voz": 0.5, "intensidad_haptica": 1, "guia_sonora": "si"},
        {"velocidad_voz": 0.5, "intensidad_haptica": 1, "guia_sonora": 1},
        {"velocidad_voz": "rapida", "intensidad_haptica": 1, "guia_sonora": True},
        {"velocidad_voz": 0.5, "guia_sonora": True},  # no hay actualización parcial
        {"velocidad_voz": 0.5, "intensidad_haptica": 1, "guia_sonora": True, "nombre": "Ana"},
    ],
)
def test_preferencias_no_validas(api, ana, motor, cuerpo):
    respuesta = api.put(PREFERENCIAS, json=cuerpo, headers=ana)
    assert respuesta.status_code == 422
    assert respuesta.json()["codigo"] == "datos_invalidos"
    assert consulta(motor, "SELECT count(*) FROM preferencias") == [(0,)]


# ---------------------------------------------------------------------------- vocabulario


def test_crear_listar_modificar_y_borrar_un_objeto(api, ana):
    assert api.get(VOCABULARIO, headers=ana).json() == []
    objeto_id = str(uuid.uuid4())

    creado = guardar(api, ana, GAFAS, objeto_id)
    assert creado.status_code == 201
    assert creado.json() | GAFAS | {"id": objeto_id} == creado.json()
    assert api.get(VOCABULARIO, headers=ana).json() == [creado.json()]

    cambio = {"alias": "mis gafas", "descripcion_en": "black glasses with a thick frame"}
    modificado = guardar(api, ana, cambio, objeto_id)
    assert modificado.status_code == 200
    assert modificado.json()["descripcion_en"] == cambio["descripcion_en"]
    assert modificado.json()["actualizado"] > creado.json()["actualizado"]
    assert len(api.get(VOCABULARIO, headers=ana).json()) == 1

    assert api.delete(f"{VOCABULARIO}/{objeto_id}", headers=ana).status_code == 204
    assert api.get(VOCABULARIO, headers=ana).json() == []
    # Borrar otra vez (la app reintenta tras un fallo de red) no es un error.
    assert api.delete(f"{VOCABULARIO}/{objeto_id}", headers=ana).status_code == 204


def test_repetir_el_mismo_put_no_duplica(api, ana, motor):
    objeto_id = str(uuid.uuid4())
    assert guardar(api, ana, GAFAS, objeto_id).status_code == 201
    assert guardar(api, ana, GAFAS, objeto_id).status_code == 200
    assert consulta(motor, "SELECT count(*) FROM objeto_personal") == [(1,)]


def test_el_listado_va_por_orden_alfabetico_sin_distinguir_mayusculas(api, ana):
    for alias in ("mochila", "Cartera", "auriculares"):
        guardar(api, ana, {"alias": alias, "descripcion_en": "thing"})
    assert [o["alias"] for o in api.get(VOCABULARIO, headers=ana).json()] == [
        "auriculares",
        "Cartera",
        "mochila",
    ]


def test_los_textos_se_guardan_sin_espacios_en_los_extremos(api, ana):
    creado = guardar(api, ana, {"alias": "  mis llaves ", "descripcion_en": " black car key  "})
    assert creado.json()["alias"] == "mis llaves"
    assert creado.json()["descripcion_en"] == "black car key"


def test_alias_repetido_en_la_misma_cuenta(api, ana, luis):
    assert guardar(api, ana).status_code == 201
    repetido = guardar(api, ana, {"alias": "MIS GAFAS", "descripcion_en": "red glasses"})
    assert repetido.status_code == 409
    assert repetido.json()["codigo"] == "alias_en_uso"
    # Otra cuenta sí puede usar el mismo alias.
    assert guardar(api, luis).status_code == 201

    # Tampoco se puede renombrar un objeto con el alias de otro.
    otro_id = str(uuid.uuid4())
    guardar(api, ana, {"alias": "mi cartera", "descripcion_en": "brown wallet"}, otro_id)
    assert guardar(api, ana, GAFAS, otro_id).status_code == 409
    assert {o["alias"] for o in api.get(VOCABULARIO, headers=ana).json()} == {
        "mis gafas",
        "mi cartera",
    }


def test_una_cuenta_no_ve_ni_toca_los_objetos_de_otra(api, ana, luis):
    objeto_id = str(uuid.uuid4())
    guardar(api, ana, GAFAS, objeto_id)

    assert api.get(VOCABULARIO, headers=luis).json() == []
    intento = guardar(api, luis, {"alias": "mío", "descripcion_en": "mine"}, objeto_id)
    assert intento.status_code == 409
    assert intento.json()["codigo"] == "identificador_en_uso"
    assert GAFAS["alias"] not in intento.text
    # El borrado responde igual que si no existiera y no borra nada.
    assert api.delete(f"{VOCABULARIO}/{objeto_id}", headers=luis).status_code == 204
    assert [o["alias"] for o in api.get(VOCABULARIO, headers=ana).json()] == ["mis gafas"]


@pytest.mark.parametrize(
    "cuerpo",
    [
        {"alias": "", "descripcion_en": "black glasses"},
        {"alias": "   ", "descripcion_en": "black glasses"},
        {"alias": "a" * 81, "descripcion_en": "black glasses"},
        {"alias": "mis gafas", "descripcion_en": "g" * 121},
        {"alias": "mis gafas", "descripcion_en": ""},
        {"alias": "mis\ngafas", "descripcion_en": "black glasses"},
        {"alias": "mis gafas", "descripcion_en": "black\x00glasses"},
        {"alias": "mis gafas"},
        {"alias": "mis gafas", "descripcion_en": "black glasses", "vector": [0.1, 0.2]},
        {"alias": "mis gafas", "descripcion_en": "black glasses", "foto": "aGVsbG8="},
    ],
)
def test_objetos_no_validos(api, ana, motor, cuerpo):
    respuesta = guardar(api, ana, cuerpo)
    assert respuesta.status_code == 422
    assert respuesta.json()["codigo"] == "datos_invalidos"
    assert consulta(motor, "SELECT count(*) FROM objeto_personal") == [(0,)]


def test_el_identificador_debe_ser_un_uuid(api, ana):
    assert api.put(f"{VOCABULARIO}/1", json=GAFAS, headers=ana).status_code == 422
    assert api.delete(f"{VOCABULARIO}/gafas", headers=ana).status_code == 422


def test_limite_de_objetos_por_cuenta(api, ana, luis, monkeypatch):
    monkeypatch.setattr(sincronizacion, "MAX_OBJETOS", 3)
    ids = [str(uuid.uuid4()) for _ in range(3)]
    for i, objeto_id in enumerate(ids):
        datos = {"alias": f"objeto {i}", "descripcion_en": "thing"}
        assert guardar(api, ana, datos, objeto_id).status_code == 201
    lleno = guardar(api, ana, {"alias": "uno más", "descripcion_en": "thing"})
    assert lleno.status_code == 409
    assert lleno.json()["codigo"] == "vocabulario_lleno"
    # Con el vocabulario lleno se puede seguir modificando lo que hay; y el tope es por cuenta.
    cambio = {"alias": "objeto 0", "descripcion_en": "another thing"}
    assert guardar(api, ana, cambio, ids[0]).status_code == 200
    assert guardar(api, luis).status_code == 201


def test_borrar_la_cuenta_borra_lo_sincronizado(api, ana, motor):
    guardar(api, ana)
    api.put(
        PREFERENCIAS,
        json={"velocidad_voz": 0.5, "intensidad_haptica": 1, "guia_sonora": True},
        headers=ana,
    )
    assert api.delete("/v1/cuentas/yo", headers=ana).status_code == 204
    assert consulta(motor, "SELECT count(*) FROM objeto_personal") == [(0,)]
    assert consulta(motor, "SELECT count(*) FROM preferencias") == [(0,)]
    assert api.get(VOCABULARIO, headers=ana).status_code == 401
