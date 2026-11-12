# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Pruebas de las primitivas de seguridad y del límite de peticiones (S02). Sin base de datos."""

import uuid
from datetime import timedelta

import jwt
import pytest

from plataforma import seguridad
from plataforma.configuracion import Ajustes
from plataforma.limitador import Limitador

SECRETO = "secreto-de-pruebas-con-mas-de-32-bytes-0123456789"
CUENTA, FAMILIA = uuid.uuid4(), uuid.uuid4()


# ------------------------------------------------------------------------------ contraseñas


def test_el_hash_es_argon2id_con_sal_distinta_cada_vez():
    uno, otro = seguridad.hash_de_contrasena("correcta"), seguridad.hash_de_contrasena("correcta")
    assert uno.startswith("$argon2id$v=19$m=65536,t=3,p=4$")
    assert uno != otro
    assert "correcta" not in uno


def test_verificacion_de_la_contrasena():
    guardado = seguridad.hash_de_contrasena("la buena ñ 🔑")
    assert seguridad.contrasena_correcta(guardado, "la buena ñ 🔑")
    assert not seguridad.contrasena_correcta(guardado, "la mala")
    assert not seguridad.contrasena_correcta(guardado, "")


def test_sin_cuenta_o_con_hash_corrupto_nunca_es_correcta():
    assert not seguridad.contrasena_correcta(None, "cualquiera")
    assert not seguridad.contrasena_correcta("esto no es un hash", "cualquiera")


def test_detecta_un_hash_con_parametros_antiguos():
    from argon2 import PasswordHasher

    antiguo = PasswordHasher(time_cost=1, memory_cost=8 * 1024, parallelism=1).hash("clave")
    assert seguridad.hay_que_actualizar_hash(antiguo)
    assert not seguridad.hay_que_actualizar_hash(seguridad.hash_de_contrasena("clave"))


# ---------------------------------------------------------------------------- token de acceso


def test_el_token_de_acceso_vuelve_con_cuenta_y_familia():
    token = seguridad.crear_token_acceso(CUENTA, FAMILIA, SECRETO, 15)
    assert seguridad.leer_token_acceso(token, SECRETO) == seguridad.Acceso(CUENTA, FAMILIA)
    contenido = jwt.decode(token, SECRETO, algorithms=["HS256"])
    assert contenido["exp"] - contenido["iat"] == 15 * 60
    assert set(contenido) == {"sub", "fam", "iat", "exp"}  # ni email ni ningún otro dato


def test_token_caducado():
    hace_16_min = seguridad.ahora() - timedelta(minutes=16)
    token = seguridad.crear_token_acceso(CUENTA, FAMILIA, SECRETO, 15, momento=hace_16_min)
    with pytest.raises(seguridad.TokenInvalido):
        seguridad.leer_token_acceso(token, SECRETO)


def test_token_firmado_con_otra_clave_o_manipulado():
    token = seguridad.crear_token_acceso(
        CUENTA, FAMILIA, "otra-clave-distinta-de-mas-de-32-bytes!!", 15
    )
    with pytest.raises(seguridad.TokenInvalido):
        seguridad.leer_token_acceso(token, SECRETO)
    cabecera, contenido, firma = seguridad.crear_token_acceso(CUENTA, FAMILIA, SECRETO, 15).split(
        "."
    )
    otro = seguridad.crear_token_acceso(uuid.uuid4(), FAMILIA, SECRETO, 15).split(".")[1]
    with pytest.raises(seguridad.TokenInvalido):
        seguridad.leer_token_acceso(f"{cabecera}.{otro}.{firma}", SECRETO)


def test_token_sin_firma_o_con_otro_algoritmo():
    momento = seguridad.ahora()
    contenido = {
        "sub": str(CUENTA),
        "fam": str(FAMILIA),
        "iat": momento,
        "exp": momento + timedelta(minutes=15),
    }
    sin_firma = jwt.encode(contenido, None, algorithm="none")
    hs512 = jwt.encode(contenido, SECRETO * 2, algorithm="HS512")
    for token in (sin_firma, hs512, "", "no.es.un-jwt"):
        with pytest.raises(seguridad.TokenInvalido):
            seguridad.leer_token_acceso(token, SECRETO)


@pytest.mark.parametrize("falta", ["sub", "fam", "exp", "iat"])
def test_token_al_que_le_falta_un_dato(falta):
    momento = seguridad.ahora()
    contenido = {
        "sub": str(CUENTA),
        "fam": str(FAMILIA),
        "iat": momento,
        "exp": momento + timedelta(minutes=15),
    }
    del contenido[falta]
    with pytest.raises(seguridad.TokenInvalido):
        seguridad.leer_token_acceso(jwt.encode(contenido, SECRETO, algorithm="HS256"), SECRETO)


def test_token_con_identificador_que_no_es_uuid():
    momento = seguridad.ahora()
    contenido = {"sub": "1", "fam": str(FAMILIA), "iat": momento, "exp": momento + timedelta(1)}
    with pytest.raises(seguridad.TokenInvalido):
        seguridad.leer_token_acceso(jwt.encode(contenido, SECRETO, algorithm="HS256"), SECRETO)


# -------------------------------------------------------------------------- token de refresco


def test_token_de_refresco_aleatorio_y_su_hash():
    tokens = {seguridad.nuevo_token_refresco() for _ in range(200)}
    assert len(tokens) == 200
    assert all(len(t) >= 43 for t in tokens)  # 32 bytes en base64 sin relleno
    un_token = tokens.pop()
    resumen = seguridad.hash_de_token(un_token)
    assert len(resumen) == 64 and set(resumen) <= set("0123456789abcdef")
    assert resumen == seguridad.hash_de_token(un_token) != seguridad.hash_de_token(tokens.pop())


# ------------------------------------------------------------------------------ ajustes


def test_la_api_no_arranca_con_una_clave_de_firma_corta():
    with pytest.raises(RuntimeError, match="32 bytes"):
        Ajustes(bd_url="postgresql+psycopg://x", jwt_secreto="corta")
    assert Ajustes(bd_url="postgresql+psycopg://x", jwt_secreto=SECRETO).minutos_acceso == 15


# ------------------------------------------------------------------------------ limitador


class Reloj:
    def __init__(self):
        self.t = 1000.0

    def __call__(self):
        return self.t


def test_limitador_admite_el_maximo_y_luego_pide_esperar():
    reloj = Reloj()
    limitador = Limitador(reloj)
    assert [limitador.consumir("ip", 3, 60) for _ in range(3)] == [0, 0, 0]
    assert limitador.consumir("ip", 3, 60) == 60
    reloj.t += 20
    assert limitador.consumir("ip", 3, 60) == 40
    assert limitador.consumir("otra ip", 3, 60) == 0  # cada clave cuenta por separado


def test_limitador_ventana_deslizante():
    reloj = Reloj()
    limitador = Limitador(reloj)
    limitador.consumir("ip", 2, 60)
    reloj.t += 30
    limitador.consumir("ip", 2, 60)
    reloj.t += 30  # sale de la ventana la primera, no la segunda
    assert limitador.consumir("ip", 2, 60) == 0
    assert limitador.consumir("ip", 2, 60) == 30


def test_limitador_consultar_no_cuenta_y_olvidar_borra():
    reloj = Reloj()
    limitador = Limitador(reloj)
    for _ in range(5):
        assert limitador.espera("email", 2, 900) == 0
    limitador.anotar("email", 900)
    limitador.anotar("email", 900)
    assert limitador.espera("email", 2, 900) == 900
    limitador.olvidar("email")
    assert limitador.espera("email", 2, 900) == 0


def test_limitador_no_acumula_claves_sin_actividad():
    reloj = Reloj()
    limitador = Limitador(reloj)
    for i in range(999):
        limitador.anotar(f"ip-{i}", 60)
    reloj.t += 61
    limitador.anotar("la que dispara la limpieza", 60)
    assert list(limitador._marcas) == ["la que dispara la limpieza"]
