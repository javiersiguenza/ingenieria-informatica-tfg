# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Pruebas de la API de autenticación (S02; RF-14, RNF-09) contra un PostgreSQL real."""

import dataclasses
import uuid
from datetime import timedelta

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import text

from plataforma import seguridad
from plataforma.api import crear_app
from plataforma.configuracion import Ajustes

SECRETO = "secreto-de-pruebas-con-mas-de-32-bytes-0123456789"
EMAIL, CLAVE = "ana@example.com", "una frase larga 1"
ALTA = {"email": EMAIL, "contrasena": CLAVE}


@pytest.fixture
def ajustes(url_temporal):
    # Límites holgados: los estrictos se prueban aparte.
    return Ajustes(
        bd_url=url_temporal,
        jwt_secreto=SECRETO,
        altas_por_hora=100,
        intentos_por_minuto=100,
        fallos_por_email=100,
    )


@pytest.fixture
def api(motor, ajustes):
    with TestClient(crear_app(ajustes, motor)) as cliente:
        yield cliente
    with motor.begin() as conexion:
        conexion.execute(text("TRUNCATE cuenta CASCADE"))


def api_con(motor, ajustes, **cambios) -> TestClient:
    return TestClient(crear_app(dataclasses.replace(ajustes, **cambios), motor))


def cabecera(tokens: dict) -> dict:
    return {"Authorization": f"Bearer {tokens['token_acceso']}"}


def alta(api, **cambios) -> dict:
    respuesta = api.post("/v1/cuentas", json=ALTA | cambios)
    assert respuesta.status_code == 201, respuesta.text
    return respuesta.json()


def refrescar(api, token: str):
    return api.post("/v1/sesiones/refresco", json={"token_refresco": token})


def consulta(motor, sql: str, **parametros):
    with motor.connect() as conexion:
        return conexion.execute(text(sql), parametros).all()


# -------------------------------------------------------------------------------- salud


def test_salud(api):
    assert api.get("/v1/salud").json() == {"estado": "ok"}


def test_la_documentacion_no_se_publica_salvo_en_desarrollo(api, motor, ajustes):
    respuesta = api.get("/v1/docs")
    assert respuesta.status_code == 404
    assert respuesta.json()["codigo"] == "http_404"  # también los errores genéricos en el formato
    assert api.get("/v1/openapi.json").status_code == 404
    assert api_con(motor, ajustes, documentacion=True).get("/v1/openapi.json").status_code == 200


# --------------------------------------------------------------------------------- alta


def test_alta_devuelve_tokens_y_guarda_solo_hashes(api, motor):
    respuesta = api.post("/v1/cuentas", json={"email": "  Ana@Example.COM ", "contrasena": CLAVE})
    assert respuesta.status_code == 201
    assert respuesta.headers["cache-control"] == "no-store"
    tokens = respuesta.json()
    assert set(tokens) == {"token_acceso", "tipo", "caduca_en", "token_refresco"}
    assert tokens["tipo"] == "Bearer" and tokens["caduca_en"] == 15 * 60

    [(cuenta_id, email, hash_contrasena)] = consulta(
        motor, "SELECT id, email, hash_contrasena FROM cuenta"
    )
    assert email == EMAIL  # normalizado
    assert hash_contrasena.startswith("$argon2id$") and CLAVE not in hash_contrasena
    acceso = seguridad.leer_token_acceso(tokens["token_acceso"], SECRETO)
    assert acceso.cuenta_id == cuenta_id

    [(hash_token, familia, dias)] = consulta(
        motor,
        "SELECT hash_token, familia_id, extract(epoch FROM caduca - creado) / 86400 "
        "FROM token_refresco",
    )
    assert hash_token == seguridad.hash_de_token(tokens["token_refresco"])
    assert familia == acceso.familia_id
    assert 29.9 < float(dias) < 30.1


def test_alta_con_email_ya_registrado(api):
    alta(api)
    respuesta = api.post("/v1/cuentas", json={"email": "ANA@example.com", "contrasena": CLAVE})
    assert respuesta.status_code == 409
    assert respuesta.json()["codigo"] == "email_en_uso"


@pytest.mark.parametrize(
    "datos, campo",
    [
        ({"email": EMAIL, "contrasena": "corta 7"}, "contrasena"),
        ({"email": EMAIL, "contrasena": "x" * 129}, "contrasena"),
        ({"email": "sin-arroba.example.com", "contrasena": CLAVE}, "email"),
        ({"email": "ana@sin-punto", "contrasena": CLAVE}, "email"),
        ({"email": "ana maria@example.com", "contrasena": CLAVE}, "email"),
        ({"email": "aña@example.com", "contrasena": CLAVE}, "email"),
        ({"email": "a" * 250 + "@example.com", "contrasena": CLAVE}, "email"),
        ({"email": "ana.lopez@example.com", "contrasena": "Ana.Lopez@example.com"}, ""),
        ({"email": EMAIL}, "contrasena"),
        ({"email": EMAIL, "contrasena": CLAVE, "nombre": "Ana"}, "nombre"),  # ni un dato de más
    ],
)
def test_alta_con_datos_no_validos(api, motor, datos, campo):
    respuesta = api.post("/v1/cuentas", json=datos)
    assert respuesta.status_code == 422
    cuerpo = respuesta.json()
    assert cuerpo["codigo"] == "datos_invalidos"
    assert [c["campo"] for c in cuerpo["campos"]] == [campo]
    # La respuesta no repite lo recibido (podría ser una contraseña).
    assert datos.get("contrasena", "no hay") not in respuesta.text
    assert consulta(motor, "SELECT count(*) FROM cuenta") == [(0,)]


# ---------------------------------------------------------------------- inicio de sesión


def test_inicio_de_sesion(api):
    de_alta = alta(api)
    respuesta = api.post("/v1/sesiones", json={"email": "Ana@example.com", "contrasena": CLAVE})
    assert respuesta.status_code == 200
    assert respuesta.headers["cache-control"] == "no-store"
    tokens = respuesta.json()
    una = seguridad.leer_token_acceso(de_alta["token_acceso"], SECRETO)
    otra = seguridad.leer_token_acceso(tokens["token_acceso"], SECRETO)
    assert una.cuenta_id == otra.cuenta_id
    assert una.familia_id != otra.familia_id  # cada inicio de sesión es una familia nueva


def test_mismo_error_si_falla_la_contrasena_o_no_existe_la_cuenta(api):
    alta(api)
    mala = api.post("/v1/sesiones", json={"email": EMAIL, "contrasena": "otra distinta"})
    nadie = api.post("/v1/sesiones", json={"email": "nadie@example.com", "contrasena": CLAVE})
    assert mala.status_code == nadie.status_code == 401
    assert mala.json() == nadie.json()
    assert mala.json()["codigo"] == "credenciales_invalidas"


def test_el_inicio_de_sesion_actualiza_un_hash_antiguo(api, motor):
    from argon2 import PasswordHasher

    antiguo = PasswordHasher(time_cost=1, memory_cost=8 * 1024, parallelism=1).hash(CLAVE)
    with motor.begin() as conexion:
        conexion.execute(
            text("INSERT INTO cuenta (email, hash_contrasena) VALUES (:e, :h)"),
            {"e": EMAIL, "h": antiguo},
        )
    assert api.post("/v1/sesiones", json=ALTA).status_code == 200
    [(nuevo,)] = consulta(motor, "SELECT hash_contrasena FROM cuenta")
    assert nuevo != antiguo and not seguridad.hay_que_actualizar_hash(nuevo)
    assert api.post("/v1/sesiones", json=ALTA).status_code == 200


# --------------------------------------------------------------------- rutas protegidas

PROTEGIDAS = [("DELETE", "/v1/sesiones/actual"), ("DELETE", "/v1/cuentas/yo")]


@pytest.mark.parametrize("metodo, ruta", PROTEGIDAS)
def test_sin_token_valido_responde_401(api, metodo, ruta):
    cuenta_id = seguridad.leer_token_acceso(alta(api)["token_acceso"], SECRETO).cuenta_id
    hace_16_min = seguridad.ahora() - timedelta(minutes=16)
    cabeceras = [
        {},
        {"Authorization": "Bearer no-es-un-token"},
        {"Authorization": "Basic YW5hOmNsYXZl"},
        # caducado
        {
            "Authorization": "Bearer "
            + seguridad.crear_token_acceso(cuenta_id, uuid.uuid4(), SECRETO, 15, hace_16_min)
        },
        # firmado con otra clave
        {
            "Authorization": "Bearer "
            + seguridad.crear_token_acceso(cuenta_id, uuid.uuid4(), "x" * 40, 15)
        },
        # bien firmado, de una cuenta que no existe
        {
            "Authorization": "Bearer "
            + seguridad.crear_token_acceso(uuid.uuid4(), uuid.uuid4(), SECRETO, 15)
        },
    ]
    for cabeceras_http in cabeceras:
        respuesta = api.request(metodo, ruta, headers=cabeceras_http)
        assert respuesta.status_code == 401, cabeceras_http
        assert respuesta.json()["codigo"] == "no_autenticado"
        assert respuesta.headers["www-authenticate"] == "Bearer"
    # El token de refresco no sirve como token de acceso.
    refresco = alta(api, email="otra@example.com")["token_refresco"]
    sin_acceso = api.request(metodo, ruta, headers={"Authorization": f"Bearer {refresco}"})
    assert sin_acceso.status_code == 401


# ------------------------------------------------------------------------------ refresco


def test_el_refresco_rota_el_token(api, motor):
    primero = alta(api)
    respuesta = refrescar(api, primero["token_refresco"])
    assert respuesta.status_code == 200
    assert respuesta.headers["cache-control"] == "no-store"
    segundo = respuesta.json()
    assert segundo["token_refresco"] != primero["token_refresco"]
    una = seguridad.leer_token_acceso(primero["token_acceso"], SECRETO)
    otra = seguridad.leer_token_acceso(segundo["token_acceso"], SECRETO)
    assert una == otra  # misma cuenta y misma familia
    assert consulta(
        motor, "SELECT count(*), count(revocado), count(DISTINCT familia_id) FROM token_refresco"
    ) == [(2, 1, 1)]
    assert refrescar(api, segundo["token_refresco"]).status_code == 200


def test_reutilizar_un_refresco_ya_usado_cierra_toda_la_sesion(api, motor):
    primero = alta(api)
    otra_sesion = api.post("/v1/sesiones", json=ALTA).json()
    segundo = refrescar(api, primero["token_refresco"]).json()

    repetido = refrescar(api, primero["token_refresco"])  # ¿robado?
    assert repetido.status_code == 401
    assert repetido.json()["codigo"] == "refresco_invalido"
    # El token vigente de esa familia cae también; la otra sesión de la cuenta, no.
    assert refrescar(api, segundo["token_refresco"]).status_code == 401
    assert refrescar(api, otra_sesion["token_refresco"]).status_code == 200


def test_refresco_desconocido_o_caducado(api, motor):
    tokens = alta(api)
    assert refrescar(api, seguridad.nuevo_token_refresco()).status_code == 401
    # El token de acceso no sirve como refresco (ni siquiera cabe en el campo).
    assert refrescar(api, tokens["token_acceso"]).status_code == 422
    assert refrescar(api, "").status_code == 422
    with motor.begin() as conexion:
        conexion.execute(
            text(
                "UPDATE token_refresco SET creado = now() - interval '31 days', "
                "caduca = now() - interval '1 day'"
            )
        )
    caducado = refrescar(api, tokens["token_refresco"])
    assert caducado.status_code == 401
    assert caducado.json()["codigo"] == "refresco_invalido"


def test_el_refresco_limpia_los_tokens_caducados_de_la_cuenta(api, motor):
    alta(api)
    with motor.begin() as conexion:
        conexion.execute(
            text(
                "UPDATE token_refresco SET creado = now() - interval '31 days', "
                "caduca = now() - interval '1 day'"
            )
        )
    tokens = api.post("/v1/sesiones", json=ALTA).json()
    assert refrescar(api, tokens["token_refresco"]).status_code == 200
    assert consulta(motor, "SELECT count(*) FROM token_refresco WHERE caduca <= now()") == [(0,)]


# ------------------------------------------------------------------------ cierre de sesión


def test_cerrar_sesion_revoca_solo_esa_sesion(api):
    una = alta(api)
    otra = api.post("/v1/sesiones", json=ALTA).json()
    assert api.delete("/v1/sesiones/actual", headers=cabecera(una)).status_code == 204
    assert refrescar(api, una["token_refresco"]).status_code == 401
    assert refrescar(api, otra["token_refresco"]).status_code == 200
    assert api.post("/v1/sesiones", json=ALTA).status_code == 200  # se puede volver a entrar


# ------------------------------------------------------------------------ borrado de cuenta


def test_borrar_la_cuenta_borra_todo_lo_suyo(api, motor):
    tokens = alta(api)
    ajena = alta(api, email="otra@example.com")
    with motor.begin() as conexion:
        conexion.execute(
            text("INSERT INTO preferencias (cuenta_id) SELECT id FROM cuenta WHERE email = :e"),
            {"e": EMAIL},
        )
        conexion.execute(
            text(
                "INSERT INTO objeto_personal (cuenta_id, alias, descripcion_en) "
                "SELECT id, 'mis gafas', 'black glasses' FROM cuenta WHERE email = :e"
            ),
            {"e": EMAIL},
        )
    assert api.delete("/v1/cuentas/yo", headers=cabecera(tokens)).status_code == 204

    assert consulta(motor, "SELECT email FROM cuenta") == [("otra@example.com",)]
    assert consulta(motor, "SELECT count(*) FROM token_refresco") == [(1,)]
    assert consulta(motor, "SELECT count(*) FROM preferencias") == [(0,)]
    assert consulta(motor, "SELECT count(*) FROM objeto_personal") == [(0,)]
    # Los tokens de la cuenta borrada dejan de servir en el acto, también el de acceso.
    assert api.delete("/v1/cuentas/yo", headers=cabecera(tokens)).status_code == 401
    assert refrescar(api, tokens["token_refresco"]).status_code == 401
    assert api.post("/v1/sesiones", json=ALTA).status_code == 401
    assert refrescar(api, ajena["token_refresco"]).status_code == 200
    alta(api)  # el email queda libre


# ------------------------------------------------------------------------------- límites


def test_limite_de_inicios_de_sesion_por_ip(api, motor, ajustes):
    alta(api)
    limitada = api_con(motor, ajustes, intentos_por_minuto=3)
    for _ in range(3):
        assert limitada.post("/v1/sesiones", json=ALTA).status_code == 200
    respuesta = limitada.post("/v1/sesiones", json=ALTA)
    assert respuesta.status_code == 429
    assert respuesta.json()["codigo"] == "demasiados_intentos"
    assert 1 <= int(respuesta.headers["retry-after"]) <= 60


def test_limite_de_fallos_por_email(api, motor, ajustes):
    alta(api)
    alta(api, email="otra@example.com")
    limitada = api_con(motor, ajustes, fallos_por_email=3)
    mala = {"email": EMAIL, "contrasena": "no es esta"}
    for _ in range(3):
        assert limitada.post("/v1/sesiones", json=mala).status_code == 401
    # Bloqueado un rato aunque ahora llegue la contraseña correcta; las demás cuentas, no.
    bloqueada = limitada.post("/v1/sesiones", json=ALTA)
    assert bloqueada.status_code == 429
    assert 1 <= int(bloqueada.headers["retry-after"]) <= 15 * 60
    otra = {"email": "otra@example.com", "contrasena": CLAVE}
    assert limitada.post("/v1/sesiones", json=otra).status_code == 200


def test_un_inicio_correcto_pone_a_cero_los_fallos(api, motor, ajustes):
    alta(api)
    limitada = api_con(motor, ajustes, fallos_por_email=3)
    mala = {"email": EMAIL, "contrasena": "no es esta"}
    for _ in range(2):
        for _ in range(2):
            assert limitada.post("/v1/sesiones", json=mala).status_code == 401
        assert limitada.post("/v1/sesiones", json=ALTA).status_code == 200


def test_limite_de_altas_y_de_refrescos_por_ip(api, motor, ajustes):
    limitada = api_con(motor, ajustes, altas_por_hora=2, intentos_por_minuto=2)
    tokens = [alta(limitada, email=f"p{i}@example.com") for i in range(2)]
    tercera = limitada.post("/v1/cuentas", json=ALTA)
    assert tercera.status_code == 429
    assert 1 <= int(tercera.headers["retry-after"]) <= 3600
    assert consulta(motor, "SELECT count(*) FROM cuenta") == [(2,)]

    assert refrescar(limitada, tokens[0]["token_refresco"]).status_code == 200
    assert refrescar(limitada, tokens[1]["token_refresco"]).status_code == 200
    assert refrescar(limitada, "da igual").status_code == 429
