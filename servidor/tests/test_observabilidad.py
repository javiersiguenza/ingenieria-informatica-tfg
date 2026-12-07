# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
# ruff: noqa: F811  (las fixtures importadas se usan como parámetros)
"""Registro estructurado de la API (A05), visor de registros y página de seguridad del panel
(A05, A06) y configuración remota de la app (A08)."""

import json
from datetime import UTC, datetime

import pytest
from conftest import ALTA, alta, consulta
from fastapi.testclient import TestClient
from sqlalchemy import text
from test_admin import (  # noqa: F401  (fixtures compartidas con las pruebas del panel)
    CLAVE_CIFRADO,
    administrador,
    csrf,
    entrar,
    motor_admin,
    reloj,
    ultima_auditoria,
)

from plataforma import registro
from plataforma.admin import registros
from plataforma.admin.app import crear_app
from plataforma.admin.configuracion import AjustesAdmin

LOKI = "http://loki.prueba:3100"


def lineas_de(salida: str) -> list[dict]:
    return [json.loads(linea) for linea in salida.splitlines() if linea.startswith("{")]


# ----------------------------------------------------------------- registro de la API


def test_cada_peticion_deja_una_linea_con_la_ruta_como_plantilla(api, capsys):
    tokens = alta(api)
    capsys.readouterr()
    api.put("/v1/cuentas/yo/vocabulario/11111111-1111-4111-8111-111111111111",
            headers={"Authorization": f"Bearer {tokens['token_acceso']}",
                     "X-Request-ID": "0123abcd-prueba"},
            json={"alias": "mi taza", "descripcion_en": "blue mug"})
    (linea,) = lineas_de(capsys.readouterr().out)
    assert linea["evento"] == "peticion" and linea["servicio"] == "api"
    assert linea["ruta"] == "/v1/cuentas/yo/vocabulario/{objeto_id}"  # sin el identificador
    assert linea["id_peticion"] == "0123abcd-prueba"
    assert linea["metodo"] == "PUT" and linea["estado"] in (200, 201) and linea["ms"] >= 0
    assert linea["nivel"] == "info" and "ts" in linea


def test_un_identificador_de_peticion_raro_se_sustituye(api, capsys):
    api.get("/v1/configuracion", headers={"X-Request-ID": 'x" , "nivel":"error'})
    (linea,) = lineas_de(capsys.readouterr().out)
    assert len(linea["id_peticion"]) == 36 and linea["nivel"] == "info"


def test_la_comprobacion_de_salud_no_se_anota(api, capsys):
    api.get("/v1/salud")
    assert lineas_de(capsys.readouterr().out) == []


def test_inicio_fallido_se_anota_con_el_resumen_del_email(api, ajustes, capsys):
    alta(api)
    capsys.readouterr()
    api.post("/v1/sesiones", json={"email": ALTA["email"], "contrasena": "otra contraseña"})
    (linea,) = lineas_de(capsys.readouterr().out)
    assert linea["estado"] == 401 and linea["nivel"] == "aviso"
    assert linea["codigo"] == "credenciales_invalidas" and linea["suceso"] == "inicio_fallido"
    assert linea["email_hash"] == registro.resumen_de_email(ajustes.jwt_secreto, ALTA["email"])
    assert len(linea["email_hash"]) == 16


def test_refresco_reutilizado_se_anota(api, capsys):
    tokens = alta(api)
    api.post("/v1/sesiones/refresco", json={"token_refresco": tokens["token_refresco"]})
    capsys.readouterr()
    api.post("/v1/sesiones/refresco", json={"token_refresco": tokens["token_refresco"]})
    (linea,) = lineas_de(capsys.readouterr().out)
    assert linea["suceso"] == "refresco_reutilizado" and linea["estado"] == 401


def test_los_registros_no_llevan_emails_contrasenas_ni_tokens(api, capsys):
    tokens = alta(api)
    cabeceras = {"Authorization": f"Bearer {tokens['token_acceso']}"}
    api.post("/v1/sesiones", json={"email": ALTA["email"], "contrasena": ALTA["contrasena"]})
    api.post("/v1/sesiones",
             json={"email": ALTA["email"], "contrasena": "contraseña-errónea-1"})
    api.post("/v1/cuentas",
             json={"email": "no es un email", "contrasena": "secreto-invalido-9"})
    api.get("/v1/cuentas/yo/preferencias", headers=cabeceras)
    api.post("/v1/sesiones/refresco", json={"token_refresco": tokens["token_refresco"]})
    dispositivo = api.post("/v1/dispositivos", json={"modelo": "iPhone15,3",
                                                     "version_app": "1.0 (1)"}).json()
    del_dispositivo = dispositivo["token_dispositivo"]
    api.get("/v1/escenarios", headers={"Authorization": f"Bearer {del_dispositivo}"})
    salida = capsys.readouterr().out
    assert len(lineas_de(salida)) >= 7
    for secreto in (ALTA["email"], ALTA["email"].split("@")[0], ALTA["contrasena"],
                    "contraseña-errónea-1", "secreto-invalido-9", "no es un email",
                    tokens["token_acceso"], tokens["token_refresco"], del_dispositivo):
        assert secreto not in salida


def test_resumen_de_email_es_estable_y_depende_del_secreto():
    a = registro.resumen_de_email("s" * 40, " Ana@Example.org ")
    assert a == registro.resumen_de_email("s" * 40, "ana@example.org")
    assert a != registro.resumen_de_email("t" * 40, "ana@example.org")
    assert a != registro.resumen_de_email("s" * 40, "eva@example.org")


# ------------------------------------------------------------ consulta de los registros


def test_consulta_escapa_el_texto_y_solo_admite_servicios_conocidos():
    assert registros.consulta() == '{servicio=~".+"}'
    assert registros.consulta("api", "todos", ' a"b\\c ') == '{servicio="api"} |= "a\\"b\\\\c"'
    # Un servicio inventado no llega a la consulta.
    assert registros.consulta('api"} | drop', "errores").startswith('{servicio=~".+"} | json')
    assert 'status=~"[45].."' in registros.consulta("caddy", "avisos")


def test_interpretar_cada_tipo_de_linea():
    ahora = datetime.now(UTC)
    api_ = registros.interpretar(ahora, "api", json.dumps({
        "nivel": "aviso", "evento": "peticion", "id_peticion": "abc", "metodo": "POST",
        "ruta": "/v1/sesiones", "estado": 401, "ms": 12.5, "ip": "1.2.3.4",
        "codigo": "credenciales_invalidas", "email_hash": "0011223344556677"}))
    assert api_.resumen == "POST /v1/sesiones → 401 · 12.5 ms" and api_.nivel == "aviso"
    assert api_.ip == "1.2.3.4" and api_.extras["email_hash"] == "0011223344556677"
    caddy = registros.interpretar(ahora, "caddy", json.dumps({
        "level": "info", "status": 502, "duration": 0.0312, "id_peticion": "abc",
        "request": {"method": "GET", "uri": "/v1/x?token=secreto", "client_ip": "9.9.9.9"}}))
    assert caddy.nivel == "error" and caddy.resumen == "GET /v1/x → 502 · 31 ms"
    assert "secreto" not in caddy.resumen and caddy.ip == "9.9.9.9"
    pg = registros.interpretar(ahora, "postgres", "2026-12-07 ERROR:  permission denied")
    assert pg.nivel == "error" and pg.id_peticion is None
    aviso = registros.interpretar(ahora, "caddy", '{"level":"warn","msg":"certificado"}')
    assert aviso.nivel == "aviso" and aviso.resumen == "certificado"


class LokiFalso:
    """Sustituye la llamada HTTP a Loki y recuerda las consultas recibidas."""

    def __init__(self) -> None:
        self.consultas: list[str] = []
        self.caido = False

    def __call__(self, base, ruta, parametros, espera_s=6.0):
        if self.caido:
            raise registros.LokiNoDisponible("sin conexión")
        assert base == LOKI
        self.consultas.append(parametros["query"])
        if ruta.endswith("query_range"):
            marca = str(int(datetime.now(UTC).timestamp() * 1e9))
            return {"result": [{"stream": {"servicio": "api"}, "values": [[marca, json.dumps({
                "nivel": "error", "evento": "peticion", "id_peticion": "0123abcd-ffff",
                "metodo": "GET", "ruta": "/v1/escenarios", "estado": 500, "ms": 3.2,
                "ip": "203.0.113.7", "codigo": "<script>alert(1)</script>"})]]}]}
        if "quantile_over_time" in parametros["query"]:
            return {"result": [{"metric": {"servicio": "api"}, "value": [0, "41.26"]}]}
        if "sum by (estado)" in parametros["query"]:
            return {"result": [{"metric": {"estado": "200"}, "value": [0, "90"]},
                               {"metric": {"estado": "401"}, "value": [0, "7"]},
                               {"metric": {"estado": "500"}, "value": [0, "3"]}]}
        if "inicio_fallido" in parametros["query"] and "sum by (ip)" in parametros["query"]:
            return {"result": [{"metric": {"ip": "198.51.100.9"}, "value": [0, "7"]}]}
        return {"result": []}


@pytest.fixture
def loki(monkeypatch):
    falso = LokiFalso()
    monkeypatch.setattr(registros, "_pedir", falso)
    return falso


@pytest.fixture
def panel_con_loki(motor, motor_admin, url_temporal, administrador):  # noqa: F811
    ajustes = AjustesAdmin(bd_url=url_temporal, clave_cifrado=CLAVE_CIFRADO, url_loki=LOKI,
                           hosts=("testserver", "localhost"), minutos_verificado=0)
    with TestClient(crear_app(ajustes, motor_admin), base_url="https://testserver",
                    follow_redirects=False) as cliente:
        assert entrar(cliente, administrador).status_code == 303
        yield cliente
    with motor.begin() as conexion:
        conexion.execute(text("DELETE FROM sesion_admin"))
        conexion.execute(text("UPDATE configuracion SET valor = '\"\"' WHERE clave IN "
                              "('app_mantenimiento', 'app_version_minima')"))
        conexion.execute(text("UPDATE configuracion SET valor = 'true' "
                              "WHERE clave = 'app_comprobacion_vlm'"))


def test_las_paginas_nuevas_exigen_sesion(motor_admin, url_temporal):
    ajustes = AjustesAdmin(bd_url=url_temporal, clave_cifrado=CLAVE_CIFRADO, url_loki=LOKI,
                           hosts=("testserver",))
    with TestClient(crear_app(ajustes, motor_admin), base_url="https://testserver",
                    follow_redirects=False) as cliente:
        for ruta in ("/registros", "/f/registros", "/seguridad", "/configuracion"):
            assert cliente.get(ruta).status_code == 303, ruta
        assert cliente.post("/configuracion", data={}).status_code in (303, 403)


def test_visor_de_registros(panel_con_loki, loki):
    html = panel_con_loki.get("/registros", params={
        "servicio": "api", "nivel": "errores", "q": 'x" | drop', "minutos": 360}).text
    assert loki.consultas[-1].startswith('{servicio="api"} |= "x\\" | drop" | json')
    assert "GET /v1/escenarios → 500 · 3.2 ms" in html and "203.0.113.7" in html
    assert "<script>alert(1)</script>" not in html and "&lt;script&gt;" in html  # escapado
    assert "q=0123abcd-ffff" in html  # enlace a todas las líneas de la petición
    assert "data-refrescar" not in html
    vivo = panel_con_loki.get("/registros", params={"vivo": "1", "servicio": "caddy"}).text
    assert 'data-refrescar="/f/registros?servicio=caddy' in vivo
    fragmento = panel_con_loki.get("/f/registros", params={"servicio": "inventado"})
    assert fragmento.status_code == 200 and "<html" not in fragmento.text
    assert loki.consultas[-1] == '{servicio=~".+"}'


def test_sin_loki_el_panel_sigue_funcionando(panel_con_loki, loki):
    loki.caido = True
    assert "no responde" in panel_con_loki.get("/registros").text
    seguridad_ = panel_con_loki.get("/seguridad")
    assert seguridad_.status_code == 200 and "Accesos al panel" in seguridad_.text
    assert panel_con_loki.get("/").status_code == 200


def test_pagina_de_seguridad(panel_con_loki, loki, administrador):
    # Un acceso fallido al panel: sale de la auditoría, no de Loki.
    with TestClient(panel_con_loki.app, base_url="https://testserver",
                    follow_redirects=False) as otro:
        entrar(otro, administrador, contrasena="incorrecta")
    html = panel_con_loki.get("/seguridad", params={"minutos": 60}).text
    assert all("[60m]" in c for c in loki.consultas)
    assert "198.51.100.9" in html and "41,3" in html  # IP con fallos y latencia p95
    assert "2xx: 90" in html and "5xx: 3" in html
    assert "1 fallidos" in html and administrador["usuario"] in html
    # Un intervalo no previsto no llega a la consulta.
    panel_con_loki.get("/seguridad", params={"minutos": 99999})
    assert "[1440m]" in loki.consultas[-1]


# ------------------------------------------------------------------ configuración remota


def test_configuracion_por_defecto_y_publica(api):
    respuesta = api.get("/v1/configuracion")
    assert respuesta.status_code == 200
    assert respuesta.json() == {"mantenimiento": None, "version_minima": None,
                                "comprobacion_por_defecto": True}


def test_configuracion_limita_por_ip_y_el_limite_se_anota(api, capsys):
    estados = [api.get("/v1/configuracion").status_code for _ in range(62)]
    assert estados[:60] == [200] * 60 and estados[-1] == 429
    ultima = lineas_de(capsys.readouterr().out)[-1]
    assert ultima["estado"] == 429 and ultima["codigo"] == "demasiados_intentos"
    assert ultima["ruta"] == "/v1/configuracion"


def test_cambiar_la_configuracion_desde_el_panel(panel_con_loki, administrador, api, motor):
    token = csrf(panel_con_loki, "/configuracion")
    datos = {"csrf": token, "mantenimiento": "  Parada el  lunes de 9 a 10. ",
             "version_minima": "1.2", "motivo": "Mantenimiento previsto"}
    # Sin código no cambia nada.
    sin_codigo = panel_con_loki.post("/configuracion", data=datos | {"codigo": "000000"})
    assert sin_codigo.headers["location"].endswith("error=codigo")
    assert api.get("/v1/configuracion").json()["mantenimiento"] is None
    hecho = panel_con_loki.post("/configuracion",
                                data=datos | {"codigo": administrador["codigo"]()})
    assert hecho.headers["location"].endswith("aviso=configuracion_guardada")
    assert api.get("/v1/configuracion").json() == {
        "mantenimiento": "Parada el lunes de 9 a 10.", "version_minima": "1.2",
        "comprobacion_por_defecto": False}  # la casilla no venía marcada
    auditado = ultima_auditoria(motor)
    assert auditado.accion == "configuracion_app" and auditado.motivo == "Mantenimiento previsto"
    assert auditado.administrador == administrador["usuario"]
    pagina = panel_con_loki.get("/configuracion").text
    assert 'value="Parada el lunes de 9 a 10."' in pagina and 'value="1.2"' in pagina
    # Quitar el aviso y volver a activar la comprobación.
    panel_con_loki.post("/configuracion", data={
        "csrf": token, "mantenimiento": "", "version_minima": "", "comprobacion": "1",
        "motivo": "Fin del mantenimiento", "codigo": administrador["codigo"]()})
    assert api.get("/v1/configuracion").json() == {
        "mantenimiento": None, "version_minima": None, "comprobacion_por_defecto": True}


@pytest.mark.parametrize(("campo", "valor", "error"), [
    ("version_minima", "1.2.3.4", "version"),
    ("version_minima", "uno", "version"),
    ("mantenimiento", "x" * 201, "mensaje_largo"),
    ("motivo", "ya", "motivo"),
])
def test_configuracion_no_valida(panel_con_loki, administrador, campo, valor, error):
    datos = {"csrf": csrf(panel_con_loki, "/configuracion"), "mantenimiento": "",
             "version_minima": "", "motivo": "Cambio de prueba",
             "codigo": administrador["codigo"]()} | {campo: valor}
    respuesta = panel_con_loki.post("/configuracion", data=datos)
    assert respuesta.headers["location"].endswith(f"error={error}")


def test_el_panel_no_puede_crear_claves_de_configuracion(motor_admin):  # noqa: F811
    from sqlalchemy.exc import DBAPIError

    with pytest.raises(DBAPIError), motor_admin.begin() as conexion:
        conexion.execute(text("INSERT INTO configuracion (clave, valor) VALUES "
                              "('app_mantenimiento_2', '\"\"')"))


def test_la_api_no_puede_cambiar_la_configuracion(motor_api):
    from sqlalchemy.exc import DBAPIError

    with pytest.raises(DBAPIError), motor_api.begin() as conexion:
        conexion.execute(text("UPDATE configuracion SET valor = '\"x\"' "
                              "WHERE clave = 'app_mantenimiento'"))
    assert consulta(motor_api, "SELECT count(*) AS n FROM configuracion")[0].n == 4
