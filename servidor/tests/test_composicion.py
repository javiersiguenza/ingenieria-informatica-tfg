# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Composición completa (S05): lo que se puede comprobar sin arrancarla.

Docker resuelve compose.yml y Caddy valida su configuración; las pruebas miran el resultado.
La plataforma en marcha se comprueba desde fuera con comprobar_despliegue.py.
"""

import json
import re
import shutil
import subprocess

import pytest

from tests.conftest import RAIZ

ENTORNO = {
    "POSTGRES_USER": "plataforma",
    "POSTGRES_PASSWORD": "clave-de-prueba",
    "POSTGRES_DB": "plataforma",
    "JWT_SECRETO": "secreto-de-pruebas-con-mas-de-32-bytes-0123456789",
    "GRAFANA_BD_CLAVE": "clave-de-grafana-de-prueba",
    "API_BD_CLAVE": "clave-de-la-api-de-prueba",
    "GRAFANA_ADMIN_USUARIO": "supervisor",
    "GRAFANA_ADMIN_CLAVE": "clave-del-supervisor",
    "DOMINIO": "plataforma.example.org",
    "ADMIN_BD_CLAVE": "clave-del-panel-de-prueba",
    "ADMIN_CLAVE_CIFRADO": "x" * 43 + "=",
}
IMAGEN_CADDY = "caddy:2.11.9"


def _docker(*orden: str, entorno: dict | None = None) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["docker", *orden],
        cwd=RAIZ,
        capture_output=True,
        text=True,
        timeout=120,
        # Sin el entorno del desarrollador: solo cuentan las variables de la prueba.
        env={"PATH": "/usr/local/bin:/usr/bin:/bin:/opt/homebrew/bin", **(entorno or {})},
    )


def _resolver(tmp_path, entorno: dict) -> subprocess.CompletedProcess:
    fichero = tmp_path / "prueba.env"
    fichero.write_text("".join(f"{k}={v}\n" for k, v in entorno.items()), encoding="utf-8")
    return _docker(
        "compose", "-f", "compose.yml", "--env-file", str(fichero), "config", "--format", "json"
    )


@pytest.fixture(scope="module")
def docker():
    if shutil.which("docker") is None or _docker("compose", "version").returncode != 0:
        pytest.skip("Sin Docker Compose")


@pytest.fixture(scope="module")
def composicion(docker, tmp_path_factory) -> dict:
    resultado = _resolver(tmp_path_factory.mktemp("composicion"), ENTORNO)
    assert resultado.returncode == 0, resultado.stderr
    return json.loads(resultado.stdout)


def test_servicios(composicion):
    assert set(composicion["services"]) == {
        "caddy", "api", "migraciones", "postgres", "grafana", "admin", "loki"
    }


def test_solo_caddy_publica_puertos(composicion):
    """Hacia fuera solo Caddy; el panel de administración también se publica a través de él."""
    con_puertos = {n: s["ports"] for n, s in composicion["services"].items() if s.get("ports")}
    assert set(con_puertos) == {"caddy"}
    publicados = {(p["target"], p["published"], p["protocol"]) for p in con_puertos["caddy"]}
    assert publicados == {(80, "80", "tcp"), (443, "443", "tcp")}


def test_entorno_del_panel(composicion):
    servicio = composicion["services"]["admin"]
    entorno = servicio["environment"]
    # Su propio usuario de mínimos privilegios, ni el propietario ni el de la API.
    assert entorno["BD_URL"] == (
        "postgresql+psycopg://panel_admin:clave-del-panel-de-prueba@postgres:5432/plataforma"
    )
    for secreto in ("POSTGRES_PASSWORD", "JWT_SECRETO", "API_BD_CLAVE", "GRAFANA_BD_CLAVE"):
        assert secreto not in entorno
    assert entorno["ADMIN_HOSTS"] == f"{ENTORNO['DOMINIO']},localhost,127.0.0.1"
    assert entorno["ADMIN_PREFIJO"] == "/admin"
    # La IP del cliente, de la cabecera que pone Caddy (límite de intentos por IP).
    assert "--proxy-headers" in servicio["command"]
    assert "--timeout-graceful-shutdown" in servicio["command"]
    assert servicio["read_only"] is True and servicio["cap_drop"] == ["ALL"]
    assert servicio["depends_on"]["migraciones"]["condition"] == "service_completed_successfully"
    assert "plataforma.usuario_admin" in " ".join(composicion["services"]["migraciones"]["command"])


def test_caddy_no_llega_a_la_base_de_datos(composicion):
    redes = {n: set(s["networks"]) for n, s in composicion["services"].items()}
    assert redes["caddy"] == {"frontal"}
    assert redes["postgres"] == redes["migraciones"] == {"datos"}
    assert redes["api"] == redes["grafana"] == {"frontal", "datos"}
    # El almacén de registros solo es alcanzable desde el panel (y, en el VPS, el recolector).
    assert redes["admin"] == {"frontal", "datos", "registros"}
    assert redes["loki"] == {"registros"}
    assert "ports" not in composicion["services"]["loki"]


def test_imagenes_con_version_fija(composicion):
    for nombre, servicio in composicion["services"].items():
        etiqueta = servicio["image"].rpartition(":")[2]
        assert etiqueta != "latest" and ":" in servicio["image"], nombre
    assert composicion["services"]["caddy"]["image"] == IMAGEN_CADDY


def test_la_api_espera_a_las_migraciones_y_caddy_a_la_api(composicion):
    servicios = composicion["services"]
    hecho = {"condition": "service_completed_successfully"}
    assert servicios["api"]["depends_on"]["migraciones"].items() >= hecho.items()
    assert servicios["grafana"]["depends_on"]["migraciones"].items() >= hecho.items()
    assert servicios["migraciones"]["depends_on"]["postgres"]["condition"] == "service_healthy"
    assert servicios["caddy"]["depends_on"]["api"]["condition"] == "service_healthy"
    assert servicios["migraciones"]["restart"] == "no"
    orden = " ".join(servicios["migraciones"]["command"])
    assert orden.index("alembic upgrade head") < orden.index("plataforma.lector")
    assert orden.index("alembic upgrade head") < orden.index("plataforma.usuario_api")


def test_entorno_de_la_api(composicion):
    entorno = composicion["services"]["api"]["environment"]
    # S10: la API no usa el usuario propietario (superusuario en la imagen de PostgreSQL).
    assert entorno["BD_URL"] == (
        "postgresql+psycopg://api:clave-de-la-api-de-prueba@postgres:5432/plataforma"
    )
    assert "POSTGRES_PASSWORD" not in entorno and "API_BD_CLAVE" not in entorno
    assert entorno["JWT_SECRETO"] == ENTORNO["JWT_SECRETO"]
    assert entorno["API_DOCUMENTACION"] == "0"
    # La API no recibe las credenciales de Grafana ni Caddy ninguna.
    assert not [k for k in entorno if k.startswith("GRAFANA") or k.startswith("GF_")]
    assert set(composicion["services"]["caddy"]["environment"]) == {"DOMINIO", "CUERPO_MAXIMO"}


def test_contenedores_sin_privilegios(composicion):
    for nombre, servicio in composicion["services"].items():
        assert "no-new-privileges:true" in servicio["security_opt"], nombre
        assert not servicio.get("privileged"), nombre
        assert servicio["logging"]["options"] == {"max-size": "10m", "max-file": "5"}, nombre
    for nombre in ("api", "migraciones", "admin"):
        servicio = composicion["services"][nombre]
        assert servicio["read_only"] is True and servicio["cap_drop"] == ["ALL"]
        assert not servicio.get("volumes")
    assert composicion["services"]["caddy"]["cap_add"] == ["NET_BIND_SERVICE"]


def test_grafana_bajo_paneles_y_sin_acceso_anonimo(composicion):
    entorno = composicion["services"]["grafana"]["environment"]
    assert entorno["GF_SERVER_ROOT_URL"] == "https://plataforma.example.org/paneles/"
    assert entorno["GF_SERVER_SERVE_FROM_SUB_PATH"] == "true"
    assert entorno["GF_AUTH_ANONYMOUS_ENABLED"] == "false"
    assert entorno["GF_USERS_ALLOW_SIGN_UP"] == "false"
    assert entorno["GF_SECURITY_COOKIE_SECURE"] == "true"
    assert entorno["GF_METRICS_ENABLED"] == "false"
    assert entorno["GRAFANA_BD_USUARIO"] == "grafana_lector"  # no el usuario de la API
    assert "POSTGRES_PASSWORD" not in entorno and "JWT_SECRETO" not in entorno


def test_los_datos_viven_en_volumenes(composicion):
    assert set(composicion["volumes"]) == {
        "datos_postgres",
        "datos_grafana",
        "datos_caddy",
        "config_caddy",
        "datos_loki",
    }
    montajes = {v["target"]: v for v in composicion["services"]["caddy"]["volumes"]}
    assert montajes["/data"]["source"] == "datos_caddy"  # certificados
    assert montajes["/etc/caddy/Caddyfile"]["read_only"] is True


@pytest.mark.parametrize("falta", [k for k in ENTORNO if k != "GRAFANA_ADMIN_USUARIO"])
def test_sin_una_variable_obligatoria_no_arranca(docker, tmp_path, falta):
    resultado = _resolver(tmp_path, {k: v for k, v in ENTORNO.items() if k != falta})
    assert resultado.returncode != 0
    assert falta in resultado.stderr


def test_env_ejemplo_tiene_todas_las_variables():
    usadas = set(re.findall(r"\$\{([A-Z_]+)", (RAIZ / "compose.yml").read_text(encoding="utf-8")))
    usadas |= set(
        re.findall(r"\$\{([A-Z_]+)", (RAIZ / "compose.desarrollo.yml").read_text(encoding="utf-8"))
    )
    ejemplo = (RAIZ / ".env.ejemplo").read_text(encoding="utf-8")
    declaradas = set(re.findall(r"^#? ?([A-Z_]+)=", ejemplo, flags=re.M))
    assert usadas <= declaradas, usadas - declaradas


def test_un_unico_proceso_de_uvicorn_detras_del_proxy():
    dockerfile = (RAIZ / "Dockerfile").read_text(encoding="utf-8")
    orden = dockerfile[dockerfile.rindex("CMD") :]
    assert '"--proxy-headers"' in orden and '"--no-access-log"' in orden
    assert "--workers" not in orden and "gunicorn" not in dockerfile  # límite en memoria (S02)
    assert "USER 10001" in dockerfile
    assert "--no-dev" in dockerfile and "--frozen" in dockerfile


def test_la_imagen_solo_lleva_el_codigo_de_la_plataforma():
    permitidos = (RAIZ / ".dockerignore").read_text(encoding="utf-8").split()
    assert permitidos[permitidos.index("*") + 1 :] == [
        "!pyproject.toml",
        "!uv.lock",
        "!alembic.ini",
        "!migraciones/",
        "!plataforma/",
        "**/__pycache__/",
    ]


def test_caddy_acepta_su_configuracion(docker):
    if _docker("image", "inspect", IMAGEN_CADDY).returncode != 0:
        pytest.skip(f"Sin la imagen {IMAGEN_CADDY} (docker pull)")
    resultado = _docker(
        "run", "--rm", "-e", "DOMINIO=plataforma.example.org",
        "-v", f"{RAIZ / 'caddy' / 'Caddyfile'}:/etc/caddy/Caddyfile:ro",
        IMAGEN_CADDY, "caddy", "adapt", "--config", "/etc/caddy/Caddyfile", "--validate",
    )  # fmt: skip
    assert resultado.returncode == 0, resultado.stderr
    config = json.loads(resultado.stdout[resultado.stdout.index("{") :])
    assert config["admin"] == {"disabled": True}
    servidor = config["apps"]["http"]["servers"]["srv0"]
    assert servidor["listen"] == [":443"] and servidor["protocols"] == ["h1", "h2"]
    # Cloudflare (S06): solo sus redes pueden decir cuál es la IP del cliente.
    assert servidor["client_ip_headers"] == ["CF-Connecting-IP"]
    redes = servidor["trusted_proxies"]["ranges"]
    assert len(redes) == 22 and not {"0.0.0.0/0", "::/0"} & set(redes)
    texto = json.dumps(servidor)
    # X-Forwarded-For hacia la API, Grafana y el panel de administración
    assert texto.count("http.vars.client_ip") == 4
    # El canal en directo del panel no pasa por la compresión y se envía sin retener
    assert '"flush_interval": -1' in texto
    assert '"max_size": 2000000' in texto  # tope del cuerpo de las peticiones a la API
    assert '"dial": "api:8000"' in texto and '"dial": "grafana:3000"' in texto
    assert "postgres" not in texto
