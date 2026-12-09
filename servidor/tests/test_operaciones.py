# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
# ruff: noqa: F811  (las fixtures importadas se usan como parámetros)
"""Página Operaciones del panel (A07): historial de copias y de despliegues, copia pedida desde
el panel, simulación de la purga, y los scripts del servidor que escriben esos historiales."""

import io
import json
import os
import shutil
import subprocess
import tarfile
from datetime import UTC, datetime, timedelta

import pytest
from conftest import consulta
from fastapi.testclient import TestClient
from sqlalchemy import text
from sqlalchemy.exc import DBAPIError
from test_admin import (  # noqa: F401  (fixtures compartidas con las pruebas del panel)
    CLAVE_CIFRADO,
    administrador,
    crear_metricas,
    csrf,
    entrar,
    motor_admin,
    reloj,
    ultima_auditoria,
)

from plataforma.admin import operaciones
from plataforma.admin.app import crear_app
from plataforma.admin.configuracion import AjustesAdmin
from tests.conftest import RAIZ

DESPLIEGUE = RAIZ / "despliegue"
VERSION = "a1b2c3d" + "0" * 33
ANTERIOR = "f9e8d7c" + "1" * 33


def _iso(momento: datetime) -> str:
    return momento.strftime("%Y-%m-%dT%H:%M:%SZ")


@pytest.fixture
def carpetas(tmp_path):
    for nombre in ("copias", "estado", "peticiones"):
        (tmp_path / nombre).mkdir()
    return tmp_path


@pytest.fixture
def ops(motor, motor_admin, url_temporal, carpetas, administrador):
    """Panel con las tres carpetas del servidor y la sesión ya iniciada."""
    ajustes = AjustesAdmin(
        bd_url=url_temporal, clave_cifrado=CLAVE_CIFRADO, hosts=("testserver",),
        minutos_verificado=0, dir_copias=str(carpetas / "copias"),
        dir_estado=str(carpetas / "estado"), dir_peticiones=str(carpetas / "peticiones"),
    )  # fmt: skip
    with TestClient(crear_app(ajustes, motor_admin), base_url="https://testserver",
                    follow_redirects=False) as cliente:
        assert entrar(cliente, administrador).status_code == 303
        yield cliente
    with motor.begin() as conexion:
        conexion.execute(text("TRUNCATE cuenta, dispositivo, escenario RESTART IDENTITY CASCADE"))
        conexion.execute(text("DELETE FROM sesion_admin"))
        conexion.execute(text("UPDATE configuracion SET valor = 'false' "
                              "WHERE clave = 'metricas_cerradas'"))


def _copia(carpetas, nombre, hace=timedelta(hours=1), **campos):
    """Un fichero de copia y su línea en el historial."""
    momento = datetime.now(UTC) - hace
    fichero = carpetas / "copias" / nombre
    fichero.write_bytes(b"x" * 2048)
    os.utime(fichero, (momento.timestamp(), momento.timestamp()))
    linea = {"fecha": _iso(momento), "origen": "nocturna", "resultado": "ok", "fichero": nombre,
             "bytes": 2048, "segundos": 3, "restauracion": "ok", "tablas": 13} | campos
    with (carpetas / "estado/copias.jsonl").open("a") as f:
        f.write(json.dumps(linea) + "\n")


def _despliegue(carpetas, resultado="ok", version=VERSION):
    ahora = datetime.now(UTC)
    linea = {"version": version, "anterior": ANTERIOR, "resultado": resultado,
             "inicio": _iso(ahora - timedelta(seconds=95)), "fin": _iso(ahora)}
    with (carpetas / "estado/despliegues.jsonl").open("a") as f:
        f.write(json.dumps(linea) + "\n")


# --------------------------------------------------------------------------- la página


def test_la_pagina_muestra_copias_y_despliegues(ops, carpetas):
    _copia(carpetas, "plataforma-20261208-031500.dump", hace=timedelta(days=1))
    _copia(carpetas, "plataforma-20261209-031500.dump", origen="panel")
    (carpetas / "copias/plataforma-20261101-031500.dump").write_bytes(b"anterior al historial")
    _despliegue(carpetas)
    html = ops.get("/operaciones").text
    assert html.count("<code>plataforma-") == 3
    assert "Correcta, 13 tablas" in html and "Pedida desde el panel" in html
    assert "Sin datos" in html  # la copia que no está en el historial
    assert VERSION[:7] in html and ANTERIOR[:7] in html and "Desplegada" in html
    assert "95 s" in html
    assert "Hacer una copia ahora" in html
    assert 'href="/operaciones"' in ops.get("/").text  # está en el menú


def test_sin_carpetas_configuradas_la_pagina_lo_dice(dentro_sin_carpetas):
    html = dentro_sin_carpetas.get("/operaciones").text
    assert "no guarda el historial de las copias" in html
    assert "no guarda el historial de los despliegues" in html
    assert "Hacer una copia ahora" not in html
    r = dentro_sin_carpetas.post("/operaciones/copia", data={"csrf": csrf(dentro_sin_carpetas)})
    assert "error=sin_peticiones" in r.headers["location"]


@pytest.fixture
def dentro_sin_carpetas(motor, motor_admin, url_temporal, administrador):
    ajustes = AjustesAdmin(bd_url=url_temporal, clave_cifrado=CLAVE_CIFRADO,
                           hosts=("testserver",), minutos_verificado=0)
    with TestClient(crear_app(ajustes, motor_admin), base_url="https://testserver",
                    follow_redirects=False) as cliente:
        assert entrar(cliente, administrador).status_code == 303
        yield cliente
    with motor.begin() as conexion:
        conexion.execute(text("DELETE FROM sesion_admin"))


def test_las_lineas_raras_del_historial_se_ignoran_y_nada_llega_sin_escapar(ops, carpetas):
    estado = carpetas / "estado"
    (estado / "despliegues.jsonl").write_text(
        'esto no es JSON\n[1, 2]\n{"version": "<script>alert(1)</script>", "inicio": "x"}\n'
        + json.dumps({"version": VERSION, "anterior": "<b>", "inicio": "2026-12-09T10:00:00Z",
                      "fin": "2026-12-09T10:01:00Z", "resultado": "<i>raro</i>"}) + "\n"
    )
    (estado / "copias.jsonl").write_text(
        json.dumps({"fecha": "2026-12-09T03:15:00Z", "origen": "<u>", "resultado": "ok",
                    "fichero": "../../etc/passwd", "bytes": "muchos"}) + "\n"
        + json.dumps({"fecha": "2026-12-09T03:16:00Z", "origen": "<u>", "resultado": "ok",
                      "fichero": "<img src=x>", "bytes": 5, "restauracion": "<s>"}) + "\n"
    )
    assert [d.resultado for d in operaciones.despliegues(str(estado))] == ["fallo"]
    (copia,) = operaciones.copias_hechas(str(estado))
    assert (copia.origen, copia.fichero, copia.restauracion) == ("manual", "", "omitida")
    html = ops.get("/operaciones").text
    for peligroso in ("<script>alert", "<b>", "<i>raro", "<u>", "<img", "passwd"):
        assert peligroso not in html


def test_un_despliegue_fallido_y_una_copia_dudosa_son_alertas_en_inicio(ops, carpetas):
    assert "Todo en orden" in ops.get("/").text or "copias" in ops.get("/").text
    _copia(carpetas, "plataforma-20261209-031500.dump", restauracion="fallo", tablas=0)
    _despliegue(carpetas, "revertido")
    html = ops.get("/").text
    assert "no superó la restauración de prueba" in html
    assert "se volvió a la versión anterior" in html
    with (carpetas / "estado/copias.jsonl").open("a") as f:
        f.write(json.dumps({"fecha": _iso(datetime.now(UTC)), "origen": "nocturna",
                            "resultado": "fallo", "fichero": "", "bytes": 0}) + "\n")
    _despliegue(carpetas, "fallo")
    html = ops.get("/").text
    assert "La última copia de seguridad falló" in html and "El último despliegue falló." in html
    assert "Intentos fallidos recientes" in ops.get("/operaciones").text


# ------------------------------------------------------------------- pedir una copia


def test_pedir_una_copia_deja_la_peticion_vacia_y_se_audita(ops, carpetas, motor, administrador):
    _copia(carpetas, "plataforma-20261209-031500.dump", hace=timedelta(hours=6))
    r = ops.post("/operaciones/copia", data={"csrf": csrf(ops)})
    assert r.status_code == 303 and "aviso=copia_pedida" in r.headers["location"]
    peticion = carpetas / "peticiones/copia"
    assert peticion.read_bytes() == b"" and peticion.stat().st_mode & 0o077 == 0
    auditado = ultima_auditoria(motor)
    assert (auditado.administrador, auditado.accion) == (administrador["usuario"], "copia_pedir")
    html = ops.get("/operaciones").text
    assert "Copia pedida" in html and "Hacer una copia ahora" not in html
    # Otra petición mientras tanto no hace nada ni se audita.
    r = ops.post("/operaciones/copia", data={"csrf": csrf(ops)})
    assert "error=copia_pendiente" in r.headers["location"]
    assert consulta(motor, "SELECT count(*) FROM auditoria WHERE accion = 'copia_pedir' "
                           "AND administrador = :a", a=administrador["usuario"])[0][0] == 1


def test_no_se_pide_otra_copia_si_hay_una_de_hace_un_momento(ops, carpetas):
    _copia(carpetas, "plataforma-20261209-120000.dump", hace=timedelta(minutes=2))
    r = ops.post("/operaciones/copia", data={"csrf": csrf(ops)})
    assert "error=copia_reciente" in r.headers["location"]
    assert not (carpetas / "peticiones/copia").exists()


def test_pedir_una_copia_exige_sesion_y_csrf(ops, carpetas):
    assert ops.post("/operaciones/copia", data={"csrf": "0" * 64}).status_code == 403
    ops.cookies.clear()
    assert ops.post("/operaciones/copia", data={}).status_code in (303, 401, 403)
    assert ops.get("/operaciones").headers["location"] == "/entrar"
    assert not (carpetas / "peticiones/copia").exists()


def test_una_peticion_que_nadie_atiende_es_una_alerta(ops, carpetas):
    peticion = carpetas / "peticiones/copia"
    peticion.touch()
    assert "nadie atiende" not in ops.get("/").text
    # El reloj falso de las pruebas del panel cambia time.time(): la hora, de datetime.
    viejo = datetime.now(UTC).timestamp() - 600
    os.utime(peticion, (viejo, viejo))
    assert "copia pedida desde el panel que nadie atiende" in ops.get("/").text


# ---------------------------------------------------------- recepción y simulación


def test_la_recepcion_se_cambia_desde_operaciones_y_vuelve_alli(ops, administrador):
    datos = {"csrf": csrf(ops), "cerrar": "1", "motivo": "fin de la evaluación",
             "codigo": administrador["codigo"](), "volver": "operaciones"}
    r = ops.post("/recepcion", data=datos)
    assert r.headers["location"] == "/operaciones?aviso=metricas_cerradas"
    assert "Cerrada" in ops.get("/operaciones").text
    r = ops.post("/recepcion", data={"csrf": csrf(ops), "motivo": "corto", "volver": "https://x"})
    assert r.headers["location"].startswith("/?error=")  # cualquier otro destino es Inicio


def test_la_simulacion_cuenta_lo_que_borraria_la_purga_sin_borrar_nada(ops, carpetas, motor):
    with motor.begin() as c:
        escenario = c.execute(text("INSERT INTO escenario (nombre) VALUES ('V05 · guiado') "
                                   "RETURNING id")).scalar_one()
    ids = crear_metricas(motor, n=3, esc=escenario)
    crear_metricas(motor, n=2, res="cancelado")
    with motor.begin() as c:
        c.execute(text("UPDATE sesion_busqueda SET motivo_exclusion = 'duplicada' WHERE id = :i"),
                  {"i": ids[0]})
    _copia(carpetas, "plataforma-20261209-031500.dump")
    antes = consulta(motor, "SELECT (SELECT count(*) FROM dispositivo), "
                            "(SELECT count(*) FROM sesion_busqueda), (SELECT count(*) FROM evento)")
    with ops.app.state.motor.connect() as bd:
        from sqlalchemy.orm import Session

        simulada = operaciones.simulacion(Session(bind=bd), ops.app.state.ajustes)
    assert dict(simulada["se_borra"]) == {"Instalaciones": 2, "Búsquedas": 5, "Eventos": 5}
    assert simulada["apartadas"] == 1 and simulada["copias"] == 1
    agregados = {(a["escenario"], a["resultado"]): a["n"] for a in simulada["agregados"]}
    assert agregados == {("V05 · guiado", "encontrado"): 2, ("Sin escenario", "cancelado"): 2}
    assert any("2 búsquedas válidas de 60" in p for p in simulada["pendientes"])
    html = ops.get("/operaciones").text
    assert "V05 · guiado" in html and "purgar_metricas.sh" in html
    assert "1 búsquedas apartadas" in html
    assert consulta(motor, "SELECT (SELECT count(*) FROM dispositivo), "
                           "(SELECT count(*) FROM sesion_busqueda), "
                           "(SELECT count(*) FROM evento)") == antes


def test_el_usuario_del_panel_no_puede_purgar(motor_admin):
    with pytest.raises(DBAPIError), motor_admin.begin() as bd:
        bd.execute(text("TRUNCATE dispositivo, sesion_busqueda, evento"))
    with pytest.raises(DBAPIError), motor_admin.begin() as bd:
        bd.execute(text("DELETE FROM sesion_busqueda"))


# ------------------------------------------------------------ scripts del servidor


def _docker_falso(tmp_path, cuerpo: str):
    (tmp_path / "bin").mkdir()
    docker = tmp_path / "bin/docker"
    docker.write_text(f'#!/bin/sh\necho "$*" >>"$REGISTRO"\n{cuerpo}\n')
    docker.chmod(0o755)


def _copiar(tmp_path, origen="nocturna"):
    for nombre in ("plataforma", "copias", "estado"):
        (tmp_path / nombre).mkdir(exist_ok=True)
    return subprocess.run(
        ["bash", str(DESPLIEGUE / "copia_seguridad.sh"), str(tmp_path / "plataforma"),
         str(tmp_path / "copias")],
        capture_output=True, text=True, timeout=30,
        env={"HOME": str(tmp_path), "PATH": f"{tmp_path}/bin:/usr/bin:/bin",
             "ESTADO_PLATAFORMA": str(tmp_path / "estado"), "ORIGEN_COPIA": origen,
             "REGISTRO": str(tmp_path / "ordenes")},
    )  # fmt: skip


def test_la_copia_se_restaura_de_prueba_y_lo_apunta(tmp_path):
    _docker_falso(tmp_path, 'case "$*" in *createdb*) cat >/dev/null; echo 13;; '
                            '*pg_dump*) echo volcado;; *) cat >/dev/null;; esac')
    resultado = _copiar(tmp_path)
    assert resultado.returncode == 0, resultado.stderr
    (fichero,) = (tmp_path / "copias").iterdir()
    (linea,) = (tmp_path / "estado/copias.jsonl").read_text().splitlines()
    assert json.loads(linea) | {"fecha": "", "segundos": 0} == {
        "fecha": "", "origen": "nocturna", "resultado": "ok", "fichero": fichero.name,
        "bytes": fichero.stat().st_size, "segundos": 0, "restauracion": "ok", "tablas": 13}
    (copia,) = operaciones.copias_hechas(str(tmp_path / "estado"))  # el panel la entiende
    assert copia.restauracion == "ok" and copia.fichero == fichero.name
    ordenes = (tmp_path / "ordenes").read_text()
    # En una base de datos aparte, que se borra, y después de dar la copia por buena.
    assert "comprobacion_copia" in ordenes and 'dropdb --if-exists' in ordenes
    assert ordenes.index("pg_restore --list") < ordenes.index("createdb")
    assert '--dbname="$POSTGRES_DB" >/dev/null' not in ordenes  # no restaura sobre la real


def test_si_la_restauracion_de_prueba_falla_la_copia_se_conserva_y_se_dice(tmp_path):
    _docker_falso(tmp_path, 'case "$*" in *createdb*) cat >/dev/null; exit 1;; '
                            '*pg_dump*) echo volcado;; *) cat >/dev/null;; esac')
    resultado = _copiar(tmp_path, origen="panel; rm -rf /")
    assert resultado.returncode == 0 and len(list((tmp_path / "copias").iterdir())) == 1
    linea = json.loads((tmp_path / "estado/copias.jsonl").read_text())
    assert (linea["resultado"], linea["restauracion"], linea["tablas"]) == ("ok", "fallo", 0)
    assert linea["origen"] == "manual"  # un origen que no es una palabra no se apunta tal cual


def test_una_copia_que_falla_queda_apuntada_y_no_deja_restos(tmp_path):
    _docker_falso(tmp_path, 'case "$*" in *pg_dump*) exit 1;; esac')
    resultado = _copiar(tmp_path)
    assert resultado.returncode != 0 and not list((tmp_path / "copias").iterdir())
    linea = json.loads((tmp_path / "estado/copias.jsonl").read_text())
    assert (linea["resultado"], linea["fichero"], linea["restauracion"]) == ("fallo", "", "omitida")


def test_el_historial_no_crece_sin_limite(tmp_path):
    _docker_falso(tmp_path, 'case "$*" in *createdb*) cat >/dev/null; echo 13;; '
                            '*pg_dump*) echo volcado;; *) cat >/dev/null;; esac')
    (tmp_path / "estado").mkdir()
    (tmp_path / "estado/copias.jsonl").write_text("{}\n" * 300)
    assert _copiar(tmp_path).returncode == 0
    assert len((tmp_path / "estado/copias.jsonl").read_text().splitlines()) == 200


def test_el_receptor_apunta_cada_despliegue_y_solo_cuando_empieza_a_cambiar_algo():
    s = (DESPLIEGUE / "recibir_despliegue.sh").read_text(encoding="utf-8")
    # Nada se apunta por una llamada que se rechaza (versión no válida, paquete que no es).
    assert s.index("RESULTADO=fallo") > s.index('[[ -f "$PLATAFORMA/.env" ]]')
    assert s.index("RESULTADO=fallo") < s.index("copia_seguridad.sh")
    assert "RESULTADO=revertido" in s
    assert s.rindex("RESULTADO=ok") > s.index('>"$PLATAFORMA/VERSION"')
    assert "trap 'rm -rf \"$TRABAJO\"; anotar' EXIT" in s
    assert "ORIGEN_COPIA=despliegue" in s


@pytest.mark.skipif(shutil.which("flock") is None, reason="El receptor necesita flock (Linux)")
def test_un_despliegue_que_no_arranca_queda_en_el_historial(tmp_path):
    _docker_falso(tmp_path, 'case "$*" in *" up "*) exit 1;; esac')
    (tmp_path / "plataforma").mkdir()
    (tmp_path / "plataforma/.env").write_text("DOMINIO=x.example\n")
    (tmp_path / "estado").mkdir()
    paquete = io.BytesIO()
    with tarfile.open(fileobj=paquete, mode="w:gz") as tar:
        dato = tarfile.TarInfo("compose.yml")
        tar.addfile(dato, io.BytesIO(b""))
    resultado = subprocess.run(
        ["bash", str(DESPLIEGUE / "recibir_despliegue.sh"), VERSION],
        input=paquete.getvalue(), capture_output=True, timeout=60,
        env={"HOME": str(tmp_path), "PATH": f"{tmp_path}/bin:/usr/bin:/bin",
             "ESTADO_PLATAFORMA": str(tmp_path / "estado"),
             "REGISTRO": str(tmp_path / "ordenes")},
    )  # fmt: skip
    assert resultado.returncode == 1 and b"no arranca" in resultado.stderr
    linea = json.loads((tmp_path / "estado/despliegues.jsonl").read_text())
    assert (linea["version"], linea["anterior"], linea["resultado"]) == (VERSION, "", "fallo")
    (despliegue,) = operaciones.despliegues(str(tmp_path / "estado"))
    assert despliegue.resultado == "fallo"


def test_la_copia_pedida_no_ejecuta_nada_que_venga_del_panel():
    servicio = (DESPLIEGUE / "plataforma-copia-pedida.service").read_text(encoding="utf-8")
    ruta = (DESPLIEGUE / "plataforma-copia-pedida.path").read_text(encoding="utf-8")
    assert "PathExists=/var/lib/plataforma/peticiones/copia" in ruta
    # La petición se borra siempre (si no, la unidad se relanzaría sin fin) y no se lee.
    condicion = next(x for x in servicio.splitlines() if x.startswith("ExecCondition="))
    assert condicion.index("rm -f /var/lib/plataforma/peticiones/copia") < condicion.index("find")
    assert "-mmin -5" in condicion and "cat " not in servicio
    assert "User=@USUARIO@" in servicio and "copia_seguridad.sh" in servicio
    instalar = (DESPLIEGUE / "instalar_operaciones.sh").read_text(encoding="utf-8")
    assert "-m 700 /var/lib/plataforma/peticiones" in instalar
    assert "install -o root -g root -m 755" in instalar  # el receptor sigue siendo de root
