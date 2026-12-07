# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Pruebas del panel de administración «Rastro Admin» (A01–A04): segundo factor, sesiones,
CSRF y cabeceras, permisos del rol admin_gestion, auditoría inalterable y cada módulo, también
su efecto en la API (cuenta bloqueada, escenario archivado, recepción cerrada)."""

import json
import re
import uuid

import pytest
from conftest import ALTA, alta, consulta
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, text
from sqlalchemy.exc import DBAPIError

from plataforma import usuario_admin
from plataforma.admin import consola, seguridad
from plataforma.admin.app import crear_app
from plataforma.admin.configuracion import AjustesAdmin

CLAVE_CIFRADO = seguridad.nueva_clave_cifrado()
CONTRASENA = "una contraseña de administrador"


# ------------------------------------------------------------------------------ fixtures


@pytest.fixture(scope="module")
def motor_admin(motor):
    """Conexión con un usuario de mínimos privilegios del panel, como en la composición."""
    usuario = f"admin_prueba_{uuid.uuid4().hex[:10]}"
    clave = "clave-de-pruebas-del-panel-0123456789"
    usuario_admin.crear(motor, usuario, clave)
    como_admin = create_engine(motor.url.set(username=usuario, password=clave))
    try:
        yield como_admin
    finally:
        como_admin.dispose()
        with motor.begin() as conexion:
            conexion.execute(text(f'DROP OWNED BY "{usuario}"'))
            conexion.execute(text(f'DROP ROLE "{usuario}"'))


class Reloj:
    """Reloj falso: cada código TOTP pedido es de un paso posterior (30 s más tarde)."""

    def __init__(self) -> None:
        self.t = 1_900_000_000.0

    def time(self) -> float:
        return self.t


@pytest.fixture
def reloj(monkeypatch):
    r = Reloj()
    monkeypatch.setattr(seguridad.time, "time", r.time)
    return r


@pytest.fixture
def ajustes_admin(url_temporal):
    # Sin la ventana de verificación: cada acción crítica pide su código (se prueba aparte).
    return AjustesAdmin(bd_url=url_temporal, clave_cifrado=CLAVE_CIFRADO,
                        hosts=("testserver", "localhost"), minutos_verificado=0)


@pytest.fixture
def administrador(motor, reloj):
    """Administrador nuevo (nombre único) con su secreto TOTP y sus códigos de recuperación."""
    usuario = f"adm{uuid.uuid4().hex[:8]}"
    secreto, codigos = consola.crear(motor, CLAVE_CIFRADO, usuario, CONTRASENA)

    def codigo() -> str:
        reloj.t += seguridad.PASO_S
        return seguridad.codigo_totp(secreto, seguridad.paso_actual(reloj.t))

    return {"usuario": usuario, "secreto": secreto, "codigos": codigos, "codigo": codigo}


@pytest.fixture
def panel(motor, motor_admin, ajustes_admin):
    with TestClient(crear_app(ajustes_admin, motor_admin), base_url="https://testserver",
                    follow_redirects=False) as cliente:
        yield cliente
    with motor.begin() as conexion:
        conexion.execute(text("TRUNCATE cuenta, dispositivo, escenario RESTART IDENTITY CASCADE"))
        conexion.execute(text("DELETE FROM sesion_admin"))
        conexion.execute(text("UPDATE configuracion SET valor = 'false' "
                 "WHERE clave = 'metricas_cerradas'"))


def entrar(panel, administrador, **cambios):
    datos = {"usuario": administrador["usuario"], "contrasena": CONTRASENA,
             "codigo": administrador["codigo"]()} | cambios
    return panel.post("/entrar", data=datos)


@pytest.fixture
def dentro(panel, administrador):
    respuesta = entrar(panel, administrador)
    assert respuesta.status_code == 303, respuesta.text
    return panel


def csrf(panel, ruta="/") -> str:
    html = panel.get(ruta).text
    return re.search(r'name="csrf" value="([0-9a-f]{64})"', html).group(1)


def ultima_auditoria(motor):
    return consulta(motor, "SELECT administrador, accion, objetivo, motivo, resultado "
                           "FROM auditoria ORDER BY id DESC LIMIT 1")[0]


def crear_metricas(motor, n=3, **campos) -> list[uuid.UUID]:
    with motor.begin() as c:
        disp = c.execute(text("INSERT INTO dispositivo (hash_token, modelo, version_app) VALUES "
                              "(:h, 'iPhone15,3', '1.0 (1)') RETURNING id"),
                         {"h": uuid.uuid4().hex * 2}).scalar_one()
        ids = []
        for i in range(n):
            ident = uuid.uuid4()
            valores = {"id": ident, "d": disp, "res": "encontrado", "dur": 20000 + i, "fps": 25.0,
                       "esc": None} | campos
            c.execute(text(
                "INSERT INTO sesion_busqueda (id, dispositivo_id, escenario_id, objeto_en, "
                "origen_vector, resultado, duracion_ms, fps_medio, inicio) VALUES "
                "(:id, :d, :esc, 'computer mouse', 'diccionario', :res, :dur, :fps, now())"),
                valores)
            c.execute(text("INSERT INTO evento (sesion_id, tipo, t_ms, datos) VALUES "
                           "(:s, 'deteccion', 900, '{\"hito\": \"localizado\"}')"), {"s": ident})
            ids.append(ident)
    return ids


# ----------------------------------------------------------------------- primitivas


def test_totp_vector_de_rfc_6238():
    # RFC 6238, apéndice B: secreto ASCII «12345678901234567890», t = 59 s → 94287082 (8 cifras).
    secreto = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"
    assert seguridad.codigo_totp(secreto, 59 // 30) == "287082"


def test_totp_rechaza_reutilizar_un_codigo():
    secreto = seguridad.nuevo_secreto_totp()
    ahora = 1_900_000_000.0
    codigo = seguridad.codigo_totp(secreto, seguridad.paso_actual(ahora))
    paso = seguridad.verificar_totp(secreto, codigo, 0, ahora)
    assert paso == seguridad.paso_actual(ahora)
    assert seguridad.verificar_totp(secreto, codigo, paso, ahora) is None
    assert seguridad.verificar_totp(secreto, "12345", 0, ahora) is None
    # Fuera del margen de ±1 paso
    viejo = seguridad.codigo_totp(secreto, seguridad.paso_actual(ahora) - 3)
    assert seguridad.verificar_totp(secreto, viejo, 0, ahora) is None


def test_cifrado_del_secreto():
    cifrado = seguridad.cifrar(CLAVE_CIFRADO, "SECRETO")
    assert "SECRETO" not in cifrado
    assert seguridad.descifrar(CLAVE_CIFRADO, cifrado) == "SECRETO"
    with pytest.raises(seguridad.ClaveNoValida):
        seguridad.descifrar(seguridad.nueva_clave_cifrado(), cifrado)
    with pytest.raises(seguridad.ClaveNoValida):
        AjustesAdmin(bd_url="x", clave_cifrado="corta")


def test_enmascarar_email():
    assert seguridad.enmascarar_email("javier@gmail.com") == "ja••••@g••••.com"
    assert "ana" not in seguridad.enmascarar_email("ana@example.com")


def test_codigos_de_recuperacion():
    codigos = seguridad.nuevos_codigos_recuperacion()
    assert len(set(codigos)) == 8
    assert all(seguridad.es_codigo_recuperacion(c) for c in codigos)
    assert not seguridad.es_codigo_recuperacion("123456")


# ------------------------------------------------------------------------- permisos BD


@pytest.mark.parametrize(
    "sql",
    [
        "SELECT hash_contrasena FROM cuenta",
        "SELECT hash_token FROM token_refresco",
        "SELECT hash_token FROM dispositivo",
        "INSERT INTO administrador (usuario, hash_contrasena, totp_cifrado) VALUES ('x', 'y', 'z')",
        "UPDATE administrador SET activo = false",
        "UPDATE cuenta SET email = 'otro@example.com'",
        "INSERT INTO sesion_busqueda (id) VALUES (gen_random_uuid())",
        "DELETE FROM evento",
        "TRUNCATE sesion_busqueda",
        "DELETE FROM auditoria",
        "UPDATE auditoria SET motivo = 'x'",
        "DROP TABLE escenario",
        "CREATE TABLE intrusa (x int)",
    ],
)
def test_el_rol_del_panel_no_puede(motor_admin, sql):
    with motor_admin.connect() as conexion, pytest.raises(DBAPIError) as error:
        conexion.execute(text(sql))
    assert "permission denied" in str(error.value) or "must be" in str(error.value)


def test_la_auditoria_es_inalterable_incluso_para_el_propietario(motor):
    with motor.begin() as c:
        c.execute(text("INSERT INTO auditoria (accion, resultado) VALUES ('salir', 'ok')"))
    for sql in ("UPDATE auditoria SET motivo = 'x'", "DELETE FROM auditoria",
                "TRUNCATE auditoria"):
        with motor.connect() as c, pytest.raises(DBAPIError, match="solo admite añadir"):
            c.execute(text(sql))


def test_la_api_no_ve_las_tablas_del_panel(motor_api):
    for tabla in ("administrador", "sesion_admin", "auditoria"):
        with motor_api.connect() as c, pytest.raises(DBAPIError, match="permission denied"):
            c.execute(text(f"SELECT 1 FROM {tabla}"))


# ---------------------------------------------------------------------------- acceso


def test_sin_sesion_se_va_a_entrar(panel):
    assert panel.get("/").headers["location"] == "/entrar"
    assert panel.get("/cuentas").headers["location"] == "/entrar"
    assert panel.get("/f/estado", headers={"X-Fragmento": "1"}).status_code == 401
    assert panel.get("/entrar").status_code == 200


def test_entrar_crea_una_sesion_segura(panel, motor, administrador):
    respuesta = entrar(panel, administrador)
    assert respuesta.status_code == 303 and respuesta.headers["location"] == "/"
    cookie = respuesta.headers["set-cookie"]
    assert cookie.startswith("__Host-rastro_admin=")
    for atributo in ("HttpOnly", "Secure", "SameSite=strict", "Path=/"):
        assert atributo.lower() in cookie.lower()
    valor = cookie.split(";")[0].split("=", 1)[1]
    guardados = [h for (h,) in consulta(motor, "SELECT hash_id FROM sesion_admin")]
    assert valor not in guardados and seguridad.hash_de_sesion(valor) in guardados
    assert ultima_auditoria(motor)[:2] == (administrador["usuario"], "entrar")
    assert panel.get("/").status_code == 200


@pytest.mark.parametrize("campo", ["contrasena", "codigo", "usuario"])
def test_entrar_con_un_dato_incorrecto(panel, motor, administrador, campo):
    malo = {"contrasena": "otra contraseña larga", "codigo": "000000", "usuario": "nadie"}
    respuesta = entrar(panel, administrador, **{campo: malo[campo]})
    assert respuesta.status_code == 401
    assert "set-cookie" not in respuesta.headers
    fila = ultima_auditoria(motor)
    assert fila[1] == "entrar_fallido" and fila[4] == "rechazado"
    # El nombre tecleado solo se guarda si es de un administrador.
    assert fila[0] == (None if campo == "usuario" else administrador["usuario"])


def test_un_codigo_no_vale_dos_veces(panel, administrador):
    codigo = administrador["codigo"]()
    datos = {"usuario": administrador["usuario"], "contrasena": CONTRASENA, "codigo": codigo}
    assert panel.post("/entrar", data=datos).status_code == 303
    panel.cookies.clear()
    assert panel.post("/entrar", data=datos).status_code == 401


def test_codigo_de_recuperacion_de_un_solo_uso(panel, administrador):
    codigo = administrador["codigos"][0]
    assert entrar(panel, administrador, codigo=codigo).status_code == 303
    panel.cookies.clear()
    assert entrar(panel, administrador, codigo=codigo).status_code == 401


def test_bloqueo_tras_cinco_fallos(panel, administrador):
    for _ in range(5):
        assert entrar(panel, administrador, contrasena="no es la buena").status_code == 401
    respuesta = entrar(panel, administrador)  # ahora con todo correcto
    assert respuesta.status_code == 401 and "Espera" in respuesta.text


def test_limite_por_ip(motor, motor_admin, url_temporal, administrador):
    ajustes = AjustesAdmin(bd_url=url_temporal, clave_cifrado=CLAVE_CIFRADO,
                           hosts=("testserver",), intentos_por_minuto=2)
    with TestClient(crear_app(ajustes, motor_admin), base_url="https://testserver") as cliente:
        estados = [cliente.post("/entrar", data={"usuario": "x", "contrasena": "y",
                                                 "codigo": "1"}).status_code for _ in range(3)]
    assert estados == [401, 401, 429]


def test_salir_cierra_la_sesion(dentro, motor):
    respuesta = dentro.post("/salir", data={"csrf": csrf(dentro)})
    assert respuesta.status_code == 303
    assert consulta(motor, "SELECT count(*) FROM sesion_admin")[0][0] == 0
    assert dentro.get("/").status_code == 303


def test_sesion_caducada_por_inactividad(dentro, motor):
    with motor.begin() as c:
        c.execute(text("UPDATE sesion_admin SET ultimo_uso = now() - interval '31 minutes'"))
    assert dentro.get("/").headers["location"] == "/entrar"


# --------------------------------------------------------------- defensas de la web


def test_cabeceras_de_seguridad(panel):
    cabeceras = panel.get("/entrar").headers
    assert "default-src 'none'" in cabeceras["content-security-policy"]
    assert "frame-ancestors 'none'" in cabeceras["content-security-policy"]
    assert "unsafe-inline" not in cabeceras["content-security-policy"]
    assert cabeceras["x-frame-options"] == "DENY"
    assert cabeceras["cache-control"] == "no-store"
    assert cabeceras["referrer-policy"] == "same-origin"


def test_sin_estilos_ni_scripts_en_linea(dentro, motor):
    """La CSP los bloquearía: ninguna página lleva estilos, scripts ni manejadores en línea."""
    ids = crear_metricas(motor, 2)
    for ruta in ("/", "/evaluacion", "/busquedas", f"/busquedas/{ids[0]}", "/cuentas",
                 "/instalaciones", "/auditoria", "/entrar"):
        html = dentro.get(ruta).text
        assert " style=" not in html and "<style" not in html, ruta
        assert not re.search(r"<script(?![^>]*\ssrc=)", html), ruta
        assert not re.search(r"\son[a-z]+=", html), ruta


def test_host_no_permitido(motor_admin, ajustes_admin):
    with TestClient(crear_app(ajustes_admin, motor_admin), base_url="https://malo.example") as c:
        assert c.get("/entrar").status_code == 400


def test_post_sin_csrf_o_de_otro_origen(dentro):
    assert dentro.post("/escenarios", data={"nombre": "x"}).status_code == 403
    assert dentro.post("/escenarios", data={"nombre": "x", "csrf": "0" * 64}).status_code == 403
    token = csrf(dentro)
    respuesta = dentro.post("/escenarios", data={"nombre": "x", "csrf": token},
                            headers={"Origin": "https://malo.example"})
    assert respuesta.status_code == 403
    nulo = dentro.post("/escenarios", data={"nombre": "x", "csrf": token},
                       headers={"Origin": "null"})
    assert nulo.status_code == 403
    # Lo que manda el navegador desde el propio panel sí se acepta.
    propio = dentro.post("/escenarios", data={"nombre": "propio", "csrf": token},
                         headers={"Origin": "https://testserver"})
    assert propio.status_code == 303


# --------------------------------------------------------------------------- módulos


def test_todas_las_paginas_con_datos(dentro, motor):
    ids = crear_metricas(motor)
    alta_sql = "INSERT INTO cuenta (email, hash_contrasena) VALUES (:e, :h) RETURNING id"
    with motor.begin() as c:
        cuenta = c.execute(text(alta_sql), {"e": "ana@example.com",
                                            "h": "$argon2id$v=19$m=1,t=1,p=1$c2Fs$aGFz"}).scalar()
    for ruta in ("/", "/evaluacion", "/busquedas", "/busquedas?estado=todas",
                 f"/busquedas/{ids[0]}", "/cuentas", f"/cuentas/{cuenta}", "/instalaciones",
                 "/auditoria",
                 "/buscar?q=" + str(ids[0])[:6], "/f/estado", "/f/feed"):
        respuesta = dentro.get(ruta, headers={"X-Fragmento": "1"} if "/f/" in ruta else {})
        assert respuesta.status_code in (200, 303), (ruta, respuesta.text[:300])
    html = dentro.get("/cuentas").text
    assert "ana@example.com" not in html and "an•" in html


def test_escenarios_y_la_app(dentro, motor, api):
    token = csrf(dentro, "/evaluacion")
    assert dentro.post("/escenarios", data={"csrf": token, "nombre": "V05 · prueba"}
                       ).headers["location"].endswith("escenario_creado")
    ident = consulta(motor, "SELECT id FROM escenario WHERE nombre = 'V05 · prueba'")[0][0]
    dentro.post(f"/escenarios/{ident}/renombrar", data={"csrf": token, "nombre": "V05 · otra"})
    assert consulta(motor, "SELECT nombre FROM escenario WHERE id = :i", i=ident)[0][0] == \
        "V05 · otra"
    disp = api.post("/v1/dispositivos", json={"modelo": "iPhone15,3", "version_app": "1"}).json()
    cab = {"Authorization": f"Bearer {disp['token_dispositivo']}"}
    assert [e["id"] for e in api.get("/v1/escenarios", headers=cab).json()] == [ident]
    dentro.post(f"/escenarios/{ident}/archivar", data={"csrf": token, "archivar": "1"})
    assert api.get("/v1/escenarios", headers=cab).json() == []
    assert ultima_auditoria(motor)[1] == "escenario_archivar"


def test_no_se_renombra_un_escenario_con_busquedas(dentro, motor):
    with motor.begin() as c:
        ident = c.execute(text("INSERT INTO escenario (nombre) VALUES ('con datos') "
                               "RETURNING id")).scalar()
    crear_metricas(motor, 1, esc=ident)
    r = dentro.post(f"/escenarios/{ident}/renombrar", data={"csrf": csrf(dentro), "nombre": "z"})
    assert "con_busquedas" in r.headers["location"]


def test_apartar_una_busqueda_la_quita_de_los_paneles(dentro, motor):
    ids = crear_metricas(motor, 2)
    r = dentro.post(f"/busquedas/{ids[0]}/exclusion",
                    data={"csrf": csrf(dentro), "motivo_exclusion": "segundo_plano"})
    assert r.status_code == 303
    en_panel = {i for (i,) in consulta(motor, "SELECT id FROM panel.busquedas")}
    assert ids[0] not in en_panel and ids[1] in en_panel
    assert consulta(motor, "SELECT count(*) FROM panel.detecciones WHERE sesion_id = :i",
                    i=ids[0])[0][0] == 0
    assert ultima_auditoria(motor)[1:4] == ("busqueda_excluir", str(ids[0]), "segundo_plano")
    dentro.post(f"/busquedas/{ids[0]}/exclusion", data={"csrf": csrf(dentro),
                                                        "motivo_exclusion": ""})
    assert ids[0] in {i for (i,) in consulta(motor, "SELECT id FROM panel.busquedas")}
    malo = dentro.post(f"/busquedas/{ids[0]}/exclusion",
                       data={"csrf": csrf(dentro), "motivo_exclusion": "texto libre"})
    assert "motivo_exclusion" in malo.headers["location"]


def test_sospechosas(dentro, motor):
    crear_metricas(motor, 1, dur=765_000, fps=0.9)
    crear_metricas(motor, 1)
    html = dentro.get("/busquedas?estado=sospechosas").text
    assert "765,0 s" in html and "20,0 s" not in html


def test_exportar_csv_sin_las_apartadas(dentro, motor):
    ids = crear_metricas(motor, 2)
    with motor.begin() as c:
        c.execute(text("UPDATE sesion_busqueda SET motivo_exclusion = 'otro' WHERE id = :i"),
                  {"i": ids[0]})
    r = dentro.get("/evaluacion/exportar.csv")
    assert r.status_code == 200 and "attachment" in r.headers["content-disposition"]
    assert str(ids[1]) in r.text and str(ids[0]) not in r.text
    assert "localizado_ms" in r.text and ";900;" in r.text
    assert ultima_auditoria(motor)[1] == "evaluacion_exportar"


def test_bloquear_una_cuenta(dentro, motor, api, administrador):
    tokens = alta(api)
    cuenta = str(consulta(motor, "SELECT id FROM cuenta")[0][0])
    token = csrf(dentro)
    sin_codigo = dentro.post(f"/cuentas/{cuenta}/bloqueo",
                             data={"csrf": token, "bloquear": "1", "motivo": "pruebas de abuso",
                                   "codigo": "000000"})
    assert "error=codigo" in sin_codigo.headers["location"]
    assert consulta(motor, "SELECT bloqueada_en FROM cuenta")[0][0] is None
    r = dentro.post(f"/cuentas/{cuenta}/bloqueo",
                    data={"csrf": token, "bloquear": "1", "motivo": "pruebas de abuso",
                          "codigo": administrador["codigo"]()})
    assert "cuenta_bloqueada" in r.headers["location"]
    assert api.post("/v1/sesiones", json=ALTA).json()["codigo"] == "cuenta_bloqueada"
    refresco = api.post("/v1/sesiones/refresco",
                        json={"token_refresco": tokens["token_refresco"]})
    assert refresco.status_code in (401, 403)
    cab = {"Authorization": f"Bearer {tokens['token_acceso']}"}
    assert api.get("/v1/cuentas/yo/preferencias", headers=cab).status_code == 401
    assert ultima_auditoria(motor)[1:4] == ("cuenta_bloquear", cuenta, "pruebas de abuso")
    dentro.post(f"/cuentas/{cuenta}/bloqueo",
                data={"csrf": token, "bloquear": "0", "motivo": "fin de la prueba",
                      "codigo": administrador["codigo"]()})
    assert api.post("/v1/sesiones", json=ALTA).status_code == 200


def test_ver_email_y_exportar_cuenta(dentro, motor, api, administrador):
    cab = {"Authorization": f"Bearer {alta(api)['token_acceso']}"}
    api.put(f"/v1/cuentas/yo/vocabulario/{uuid.uuid4()}", headers=cab,
            json={"alias": "mis gafas", "descripcion_en": "black glasses"})
    cuenta = str(consulta(motor, "SELECT id FROM cuenta")[0][0])
    token = csrf(dentro)
    assert ALTA["email"] not in dentro.get(f"/cuentas/{cuenta}").text
    r = dentro.post(f"/cuentas/{cuenta}/email", data={"csrf": token, "motivo": "petición RGPD",
                                                      "codigo": administrador["codigo"]()})
    assert ALTA["email"] in r.text
    assert ultima_auditoria(motor)[1] == "cuenta_ver_email"
    r = dentro.post(f"/cuentas/{cuenta}/exportar", data={"csrf": token, "motivo": "art. 15",
                                                         "codigo": administrador["codigo"]()})
    datos = json.loads(r.text)
    assert datos["cuenta"]["email"] == ALTA["email"]
    assert datos["objetos_personales"][0]["alias"] == "mis gafas"
    assert "hash" not in r.text and "argon2" not in r.text


def test_borrar_una_cuenta_exige_confirmacion(dentro, motor, api, administrador):
    alta(api)
    cuenta = str(consulta(motor, "SELECT id FROM cuenta")[0][0])
    token = csrf(dentro)
    base = {"csrf": token, "motivo": "supresión pedida"}
    mal = dentro.post(f"/cuentas/{cuenta}/borrar",
                      data=base | {"confirmacion": "otra", "codigo": administrador["codigo"]()})
    assert "confirmacion" in mal.headers["location"]
    sin_motivo = dentro.post(f"/cuentas/{cuenta}/borrar",
                             data={"csrf": token, "confirmacion": cuenta[:8], "motivo": "x",
                                   "codigo": administrador["codigo"]()})
    assert "motivo" in sin_motivo.headers["location"]
    assert consulta(motor, "SELECT count(*) FROM cuenta")[0][0] == 1
    ok = dentro.post(f"/cuentas/{cuenta}/borrar",
                     data=base | {"confirmacion": cuenta[:8], "codigo": administrador["codigo"]()})
    assert "cuenta_borrada" in ok.headers["location"]
    assert consulta(motor, "SELECT count(*) FROM cuenta")[0][0] == 0
    assert ultima_auditoria(motor)[1:3] == ("cuenta_borrar", cuenta)


def test_buscar_cuenta_por_email_sin_dejarlo_en_la_url(dentro, motor, api):
    alta(api)
    cuenta = str(consulta(motor, "SELECT id FROM cuenta")[0][0])
    r = dentro.post("/cuentas/buscar", data={"csrf": csrf(dentro), "email": "ANA@example.com"})
    assert r.headers["location"] == f"/cuentas/{cuenta}"
    r = dentro.post("/cuentas/buscar", data={"csrf": csrf(dentro), "email": "x@example.com"})
    assert "no_encontrada" in r.headers["location"] and "example" not in r.headers["location"]


def test_cinco_codigos_fallidos_cierran_la_sesion(dentro, motor):
    with motor.begin() as c:
        ident = c.execute(text("INSERT INTO cuenta (email, hash_contrasena) VALUES "
                               "('b@example.com', '$argon2id$v=19$m=1,t=1,p=1$c2Fs$aGFz') "
                               "RETURNING id")).scalar()
    token = csrf(dentro)
    for _ in range(5):
        dentro.post(f"/cuentas/{ident}/email",
                    data={"csrf": token, "motivo": "adivinar códigos", "codigo": "111111"})
    assert dentro.get("/").headers["location"] == "/entrar"


def test_borrar_instalacion(dentro, motor, administrador):
    crear_metricas(motor, 2)
    disp = str(consulta(motor, "SELECT id FROM dispositivo")[0][0])
    r = dentro.post(f"/instalaciones/{disp}/borrar",
                    data={"csrf": csrf(dentro), "motivo": "perdió el token",
                          "confirmacion": disp[:8], "codigo": administrador["codigo"]()})
    assert "instalacion_borrada" in r.headers["location"]
    assert consulta(motor, "SELECT count(*) FROM sesion_busqueda")[0][0] == 0


def test_cerrar_la_recepcion_en_caliente(dentro, motor, api, administrador):
    datos = {"modelo": "iPhone15,3", "version_app": "1"}
    assert api.post("/v1/dispositivos", json=datos).status_code == 201
    r = dentro.post("/recepcion", data={"csrf": csrf(dentro), "cerrar": "1",
                                        "motivo": "fin de la evaluación",
                                        "codigo": administrador["codigo"]()})
    assert "metricas_cerradas" in r.headers["location"]
    assert api.post("/v1/dispositivos", json=datos).status_code == 503
    assert "Cerrada" in dentro.get("/").text
    dentro.post("/recepcion", data={"csrf": csrf(dentro), "motivo": "se reabre",
                                    "codigo": administrador["codigo"]()})
    assert api.post("/v1/dispositivos", json=datos).status_code == 201


def test_consola_nuevo_factor_cierra_sesiones(dentro, motor, administrador):
    secreto, codigos = consola.nuevo_factor(motor, CLAVE_CIFRADO, administrador["usuario"])
    assert secreto != administrador["secreto"] and len(codigos) == 8
    assert dentro.get("/").headers["location"] == "/entrar"
    with pytest.raises(ValueError):
        consola.crear(motor, CLAVE_CIFRADO, administrador["usuario"], CONTRASENA)
    with pytest.raises(ValueError):
        consola.crear(motor, CLAVE_CIFRADO, "otro", "corta")


# --------------------------------------------------------------- publicado bajo /admin (Caddy)


def test_publicado_bajo_un_prefijo(motor, motor_admin, url_temporal, administrador):
    """Detrás de Caddy el panel vive en /admin/: todo enlace, formulario, fichero estático y
    redirección debe llevar el prefijo, o la navegación acabaría en el 404 de Caddy."""
    ajustes = AjustesAdmin(bd_url=url_temporal, clave_cifrado=CLAVE_CIFRADO,
                           hosts=("testserver",), prefijo="/admin/")
    assert ajustes.prefijo == "/admin"
    try:
        with TestClient(crear_app(ajustes, motor_admin), base_url="https://testserver",
                        follow_redirects=False) as c:
            assert c.get("/admin/").headers["location"] == "/admin/entrar"
            assert c.get("/admin").headers["location"] == "/admin/entrar"
            html = c.get("/admin/entrar").text
            assert 'action="/admin/entrar"' in html and '"/admin/estaticos/admin.css?v=' in html
            assert c.get("/admin/estaticos/admin.css").status_code == 200
            r = c.post("/admin/entrar", data={"usuario": administrador["usuario"],
                                              "contrasena": CONTRASENA,
                                              "codigo": administrador["codigo"]()})
            assert r.status_code == 303 and r.headers["location"] == "/admin/"
            enlaces = set()
            for pagina in ("/admin/", "/admin/evaluacion", "/admin/busquedas", "/admin/cuentas",
                           "/admin/instalaciones", "/admin/auditoria"):
                r = c.get(pagina)
                assert r.status_code == 200, pagina
                enlaces |= set(re.findall(r'(?:href|action|src|data-refrescar)="([^"#]+)"',
                                          r.text))
            sin_prefijo = {e for e in enlaces if e.startswith("/") and
                           not e.startswith("/admin/") and e != "/admin"}
            assert not sin_prefijo
            assert '<a href="/admin/evaluacion" aria-current="page"' in c.get(
                "/admin/evaluacion").text
            assert c.get("/admin/f/estado", headers={"x-fragmento": "1"}).status_code == 200
            token = re.search(r'name="csrf" value="([0-9a-f]{64})"',
                              c.get("/admin/evaluacion").text).group(1)
            r = c.post("/admin/escenarios", data={"csrf": token, "nombre": "Con prefijo"})
            assert r.headers["location"] == "/admin/evaluacion?aviso=escenario_creado"
            # La comprobación de salud del contenedor entra sin el prefijo.
            assert c.get("/salud").text == "ok"
    finally:
        with motor.begin() as conexion:
            conexion.execute(text("TRUNCATE escenario RESTART IDENTITY CASCADE"))
            conexion.execute(text("DELETE FROM sesion_admin"))


@pytest.mark.parametrize("prefijo", ["admin", "/ad min", "/../x"])
def test_prefijo_no_valido(prefijo):
    with pytest.raises(ValueError):
        AjustesAdmin(bd_url="", clave_cifrado=CLAVE_CIFRADO, prefijo=prefijo)


# ---------------------------------------------------------- ventana de verificación (modo sudo)


def test_tras_entrar_las_acciones_no_piden_otro_codigo(motor, motor_admin, url_temporal,
                                                         administrador):
    """Tras entrar, durante 15 minutos basta el motivo; pasado el plazo vuelve a pedirse el
    código, y uno correcto abre otra ventana."""
    ajustes = AjustesAdmin(bd_url=url_temporal, clave_cifrado=CLAVE_CIFRADO,
                           hosts=("testserver",))
    try:
        with TestClient(crear_app(ajustes, motor_admin), base_url="https://testserver",
                        follow_redirects=False) as c:
            assert entrar(c, administrador).status_code == 303
            html = c.get("/").text
            assert 'name="codigo"' not in html and "no hace falta código hasta las" in html
            token = csrf(c)
            for cerrar in ("1", "0", "1"):  # tres acciones seguidas sin código
                r = c.post("/recepcion", data={"csrf": token, "motivo": "prueba de la ventana",
                                               "cerrar": cerrar})
                assert "aviso=metricas_" in r.headers["location"], r.headers["location"]
            # Pasado el plazo, hace falta el código otra vez.
            with motor.begin() as conexion:
                conexion.execute(text("UPDATE sesion_admin SET verificada_hasta = now() "
                                      "- interval '1 second'"))
            assert 'name="codigo"' in c.get("/").text
            r = c.post("/recepcion", data={"csrf": token, "motivo": "prueba de la ventana"})
            assert r.headers["location"] == "/?error=codigo"
            r = c.post("/recepcion", data={"csrf": token, "motivo": "prueba de la ventana",
                                           "codigo": administrador["codigo"]()})
            assert r.headers["location"] == "/?aviso=metricas_abiertas"
            r = c.post("/recepcion", data={"csrf": token, "motivo": "prueba de la ventana",
                                           "cerrar": "1"})
            assert r.headers["location"] == "/?aviso=metricas_cerradas"
    finally:
        with motor.begin() as conexion:
            conexion.execute(text("DELETE FROM sesion_admin"))
            conexion.execute(text("UPDATE configuracion SET valor = 'false' "
                 "WHERE clave = 'metricas_cerradas'"))


def test_la_ventana_es_de_la_sesion(motor, motor_admin, url_temporal, administrador):
    """Otra sesión del mismo administrador no hereda la verificación."""
    ajustes = AjustesAdmin(bd_url=url_temporal, clave_cifrado=CLAVE_CIFRADO,
                           hosts=("testserver",))
    try:
        with TestClient(crear_app(ajustes, motor_admin), base_url="https://testserver",
                        follow_redirects=False) as c:
            assert entrar(c, administrador).status_code == 303
        with motor.begin() as conexion:
            conexion.execute(text("UPDATE sesion_admin SET verificada_hasta = NULL"))
        with TestClient(crear_app(ajustes, motor_admin), base_url="https://testserver",
                        follow_redirects=False) as c2:
            assert entrar(c2, administrador).status_code == 303
            assert "no hace falta código" in c2.get("/").text
        with motor.connect() as conexion:
            assert conexion.execute(text(
                "SELECT count(*) FROM sesion_admin WHERE verificada_hasta IS NULL")).scalar() == 1
    finally:
        with motor.begin() as conexion:
            conexion.execute(text("DELETE FROM sesion_admin"))


# ------------------------------------------------------------- entrada en dos pasos (Safari)


def test_entrada_en_dos_pasos(panel, motor, administrador):
    """Contraseña en una página y código en otra: Safari solo propone el código de la app
    Contraseñas en un campo «one-time-code» aparte."""
    html = panel.get("/entrar").text
    assert 'name="contrasena"' in html and 'name="codigo"' not in html
    assert panel.get("/entrar/codigo").headers["location"] == "/entrar"  # sin el primer paso
    r = panel.post("/entrar", data={"usuario": administrador["usuario"], "contrasena": CONTRASENA})
    assert r.status_code == 303 and r.headers["location"] == "/entrar/codigo"
    assert "__Host-rastro_admin" not in panel.cookies  # aún sin sesión
    assert "__Host-rastro_admin_paso" in panel.cookies
    assert panel.get("/").headers["location"] == "/entrar"
    html = panel.get("/entrar/codigo").text
    assert 'autocomplete="one-time-code"' in html and 'name="contrasena"' not in html
    r = panel.post("/entrar/codigo", data={"codigo": "000000"})
    assert r.status_code == 401 and "Código incorrecto" in r.text
    r = panel.post("/entrar/codigo", data={"codigo": administrador["codigo"]()})
    assert r.status_code == 303 and r.headers["location"] == "/"
    assert "__Host-rastro_admin" in panel.cookies
    assert "__Host-rastro_admin_paso" not in panel.cookies
    assert panel.get("/").status_code == 200
    assert ultima_auditoria(motor)[1] == "entrar"


def test_dos_pasos_contrasena_incorrecta(panel, administrador):
    r = panel.post("/entrar", data={"usuario": administrador["usuario"], "contrasena": "mala"})
    assert r.status_code == 401 and "__Host-rastro_admin_paso" not in panel.cookies


def test_token_del_paso_falsificado_o_caducado(panel, administrador):
    panel.cookies.set("__Host-rastro_admin_paso", "1.9999999999.x.firma-falsa")
    assert panel.post("/entrar/codigo", data={"codigo": "123456"}).headers["location"] == (
        "/entrar")
    caducado = seguridad.token_paso(CLAVE_CIFRADO, 1, momento=0)
    assert seguridad.leer_token_paso(CLAVE_CIFRADO, caducado) is None
    vale = seguridad.token_paso(CLAVE_CIFRADO, 7)
    assert seguridad.leer_token_paso(CLAVE_CIFRADO, vale) == 7
    assert seguridad.leer_token_paso("otra" + CLAVE_CIFRADO[4:], vale) is None


def test_los_fallos_de_codigo_tambien_bloquean(panel, administrador):
    panel.post("/entrar", data={"usuario": administrador["usuario"], "contrasena": CONTRASENA})
    for _ in range(5):
        panel.post("/entrar/codigo", data={"codigo": "000000"})
    r = panel.post("/entrar/codigo", data={"codigo": administrador["codigo"]()})
    assert r.status_code == 401 and "Espera unos minutos" in r.text


def test_las_horas_se_muestran_en_hora_de_espana():
    """El contenedor está en UTC; el panel enseña la hora de Madrid (con su cambio de verano)."""
    from datetime import UTC, datetime

    from plataforma.admin import web
    assert web._fecha(datetime(2026, 12, 3, 9, 55, tzinfo=UTC), "%H:%M") == "10:55"
    assert web._fecha(datetime(2026, 7, 1, 9, 55, tzinfo=UTC), "%H:%M") == "11:55"


def test_zona_no_valida():
    from zoneinfo import ZoneInfoNotFoundError

    with pytest.raises(ZoneInfoNotFoundError):
        AjustesAdmin(bd_url="", clave_cifrado=CLAVE_CIFRADO, zona="Marte/Olympus")


# ----------------------------------------------------------- canal en directo (SSE, /f/vivo)


def _eventos(texto: str) -> list[tuple[str, object]]:
    salida = []
    for bloque in texto.split("\n\n"):
        nombre = re.search(r"^event: (\w+)$", bloque, re.M)
        datos = re.search(r"^data: (.*)$", bloque, re.M)
        if nombre and datos:
            salida.append((nombre.group(1), json.loads(datos.group(1))))
    return salida


def test_canal_en_directo(dentro, motor):
    """Pulsos con las cifras, actividad nueva (una búsqueda que llega mientras se escucha no
    hace falta: la entrada del administrador de hace un instante ya es actividad), estado de los
    servicios y cierre ordenado para que el navegador reconecte."""
    dentro.app.state.intervalo_vivo = 0.01
    crear_metricas(motor, n=2)
    with dentro.stream("GET", "/f/vivo?n=6") as r:
        assert r.status_code == 200
        assert r.headers["content-type"].startswith("text/event-stream")
        assert "no-transform" in r.headers["cache-control"]
        eventos = _eventos("".join(r.iter_text()))
    nombres = [n for n, _ in eventos]
    assert nombres[0] == "hola" and nombres[-1] == "fin"
    assert eventos[-1][1] == {"motivo": "renovar"}
    pulsos = [d for n, d in eventos if n == "pulso"]
    assert len(pulsos) == 6
    assert pulsos[-1]["k"]["busquedas_total"] == 2
    assert {"cpu", "mem_pct", "disco_pct", "hora"} <= set(pulsos[-1])
    actividad = [a for n, d in eventos if n == "actividad" for a in d]
    tipos = {a["tipo"] for a in actividad}
    assert {"busqueda", "panel"} <= tipos
    assert all("@" not in a["texto"] for a in actividad)  # nunca un email
    assert len({a["clave"] for a in actividad}) == len(actividad)  # sin repetir
    assert any(a["enlace"] and a["enlace"].startswith("/busquedas/") for a in actividad)
    assert "servicios" in nombres


def test_el_canal_no_renueva_la_sesion_y_se_cierra_si_caduca(dentro, motor):
    dentro.app.state.intervalo_vivo = 0.01
    with motor.begin() as conexion:
        conexion.execute(text("UPDATE sesion_admin SET ultimo_uso = now() - interval '29 minutes'"))
    with dentro.stream("GET", "/f/vivo?n=3") as r:
        "".join(r.iter_text())
    with motor.connect() as conexion:
        viejo = conexion.execute(text(
            "SELECT ultimo_uso < now() - interval '28 minutes' FROM sesion_admin")).scalar()
    assert viejo  # escuchar no cuenta como actividad
    with motor.begin() as conexion:
        conexion.execute(text("UPDATE sesion_admin SET ultimo_uso = now() - interval '31 minutes'"))
    r = dentro.get("/f/vivo?n=3")
    assert r.status_code == 303  # la dependencia ya la rechaza al conectar


def test_el_canal_avisa_si_la_sesion_caduca_mientras_escucha(dentro, motor, monkeypatch):
    from plataforma.admin import acceso
    dentro.app.state.intervalo_vivo = 0.01
    monkeypatch.setattr(acceso, "sesion_viva", lambda *a: False)
    with dentro.stream("GET", "/f/vivo?n=5") as r:
        eventos = _eventos("".join(r.iter_text()))
    assert eventos[-1] == ("fin", {"motivo": "sesion"})
    assert not [n for n, _ in eventos if n == "pulso"]


def test_latido_renueva_la_sesion(dentro, motor):
    with motor.begin() as conexion:
        conexion.execute(text("UPDATE sesion_admin SET ultimo_uso = now() - interval '10 minutes'"))
    assert dentro.get("/f/latido").status_code == 204
    with motor.connect() as conexion:
        assert conexion.execute(text(
            "SELECT ultimo_uso > now() - interval '1 minute' FROM sesion_admin")).scalar()


def test_canal_y_latido_sin_sesion(panel):
    assert panel.get("/f/vivo").status_code == 303
    assert panel.get("/f/latido").status_code == 303


def test_inicio_en_directo(dentro, motor):
    crear_metricas(motor, n=1)
    html = dentro.get("/").text
    assert 'data-vivo="/f/vivo"' in html and "data-en-vivo" in html
    assert 'data-grafica="cpu"' in html and 'data-v="k.busquedas_hoy"' in html
    assert 'data-anillo="k.validas"' in html and "data-servicio=" in html
    assert 'class="act act-busqueda"' in html  # actividad de las últimas 24 h
