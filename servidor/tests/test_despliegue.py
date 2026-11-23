# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Despliegue en el VPS (S06): lo que se puede comprobar sin el VPS.

El bastionado real (cortafuegos, SSH, actualizaciones) solo se comprueba en la máquina; aquí se
mira que los scripts son válidos, que el .env que genera generar_env.sh basta para levantar la
composición con los ajustes del VPS y que estos solo añaden IPv6 a la red de Caddy.
"""

import json
import re
import shutil
import subprocess

import pytest

from tests.conftest import RAIZ
from tests.test_composicion import _docker

DESPLIEGUE = RAIZ / "despliegue"
SCRIPTS = sorted(DESPLIEGUE.glob("*.sh"))


def _generar_env(tmp_path, dominio="plataforma.example.org"):
    destino = tmp_path / "vps.env"
    resultado = subprocess.run(
        ["bash", str(DESPLIEGUE / "generar_env.sh"), dominio, str(destino)],
        capture_output=True, text=True, timeout=30,
    )  # fmt: skip
    return resultado, destino


def _variables(fichero) -> dict:
    return dict(
        linea.split("=", 1)
        for linea in fichero.read_text(encoding="utf-8").splitlines()
        if linea and not linea.startswith("#")
    )


@pytest.mark.parametrize("script", SCRIPTS, ids=lambda p: p.name)
def test_los_scripts_son_bash_valido_y_estricto(script):
    assert subprocess.run(["bash", "-n", str(script)], capture_output=True).returncode == 0
    assert "set -euo pipefail" in script.read_text(encoding="utf-8")


def test_generar_env_crea_secretos_aleatorios_y_privados(tmp_path):
    resultado, destino = _generar_env(tmp_path)
    assert resultado.returncode == 0, resultado.stderr
    assert destino.stat().st_mode & 0o077 == 0  # solo lo lee su dueño
    v = _variables(destino)
    assert v["COMPOSE_FILE"] == "compose.yml:compose.vps.yml"
    assert v["DOMINIO"] == "plataforma.example.org"
    for clave in ("POSTGRES_PASSWORD", "API_BD_CLAVE", "GRAFANA_BD_CLAVE", "GRAFANA_ADMIN_CLAVE"):
        assert re.fullmatch(r"[0-9a-f]{40,}", v[clave]), clave  # sin caracteres especiales (URL)
    assert len(v["JWT_SECRETO"]) >= 64
    assert len({v[c] for c in v if "CLAVE" in c or "PASSWORD" in c}) == 4  # todas distintas
    # Ningún secreto sale por pantalla salvo la contraseña de la web de Grafana.
    for clave in ("POSTGRES_PASSWORD", "API_BD_CLAVE", "GRAFANA_BD_CLAVE", "JWT_SECRETO"):
        assert v[clave] not in resultado.stdout
    assert v["GRAFANA_ADMIN_CLAVE"] in resultado.stdout


def test_generar_env_no_sobrescribe_ni_acepta_nombres_raros(tmp_path):
    _, destino = _generar_env(tmp_path)
    antes = destino.read_text(encoding="utf-8")
    otra, _ = _generar_env(tmp_path)
    assert otra.returncode != 0 and destino.read_text(encoding="utf-8") == antes


@pytest.mark.parametrize("malo", ["", "sin-punto", "con espacio.es", "x.es;rm", "-a.es"])
def test_generar_env_rechaza_nombres_no_validos(tmp_path, malo):
    # La carpeta existe: con un nombre válido sí se crearía (lo comprueba la prueba anterior).
    resultado, destino = _generar_env(tmp_path, malo)
    assert resultado.returncode != 0
    assert "Uso:" in resultado.stderr and not destino.exists()


def test_el_env_generado_cubre_todo_lo_que_pide_compose(tmp_path):
    if shutil.which("docker") is None or _docker("compose", "version").returncode != 0:
        pytest.skip("Sin Docker Compose")
    _, destino = _generar_env(tmp_path)
    resultado = _docker(
        "compose", "--env-file", str(destino), "config", "--format", "json",
        entorno={"COMPOSE_FILE": _variables(destino)["COMPOSE_FILE"]},
    )  # fmt: skip
    assert resultado.returncode == 0, resultado.stderr
    config = json.loads(resultado.stdout)
    assert config["networks"]["frontal"].get("enable_ipv6") is True
    assert not config["networks"]["datos"].get("enable_ipv6")
    assert config["services"]["caddy"]["environment"]["DOMINIO"] == "plataforma.example.org"
    puertos = {p["published"] for p in config["services"]["caddy"]["ports"]}
    assert puertos == {"80", "443"}


def test_los_ajustes_del_vps_solo_tocan_la_red_de_caddy():
    texto = (RAIZ / "compose.vps.yml").read_text(encoding="utf-8")
    contenido = [linea for linea in texto.splitlines() if linea and not linea.startswith("#")]
    assert contenido == ["networks:", "  frontal:", "    enable_ipv6: true"]


def test_el_bastionado_cierra_lo_previsto():
    s = (DESPLIEGUE / "preparar_vps.sh").read_text(encoding="utf-8")
    for regla in (
        "PasswordAuthentication no",
        "PermitRootLogin no",
        "KbdInteractiveAuthentication no",
    ):
        assert regla in s
    assert "sshd -t" in s.split("systemctl reload ssh")[0]  # se valida antes de recargar
    abiertos = re.findall(r"^ufw (?:allow|limit) (\S+)", s, flags=re.M)
    assert abiertos == ["22/tcp", "80/tcp", "443/tcp"]
    assert "ufw default deny incoming" in s
    assert "authorized_keys" in s.split("PasswordAuthentication no")[0]  # no deja sin acceso


def _recibir(tmp_path, *argumentos, orden_ssh=None, entrada=b""):
    entorno = {"HOME": str(tmp_path), "PATH": "/usr/bin:/bin"}
    if orden_ssh is not None:
        entorno["SSH_ORIGINAL_COMMAND"] = orden_ssh
    return subprocess.run(
        ["bash", str(DESPLIEGUE / "recibir_despliegue.sh"), *argumentos],
        input=entrada, capture_output=True, env=entorno, timeout=30,
    )  # fmt: skip


@pytest.mark.parametrize("orden", ["", "bash", "ls; id", "a" * 39, "a" * 40 + "; id", "$(id)"])
def test_la_clave_de_despliegue_no_ejecuta_otras_ordenes(tmp_path, orden):
    resultado = _recibir(tmp_path, orden_ssh=orden)
    assert resultado.returncode != 0
    assert "Versión no válida" in resultado.stderr.decode()
    assert not list(tmp_path.iterdir())  # ni siquiera empieza


def test_el_receptor_conserva_el_env_y_copia_antes_de_cambiar():
    s = (DESPLIEGUE / "recibir_despliegue.sh").read_text(encoding="utf-8")
    assert "--exclude='/.env'" in s and "--delete-excluded" not in s
    cambio = s.index('sincronizar "$TRABAJO/nueva"')
    assert s.index("copia_seguridad.sh") < cambio < s.index('sincronizar "$TRABAJO/anterior"')
    assert "restart caddy grafana" in s


def test_el_flujo_despliega_solo_desde_main_y_tras_las_pruebas():
    s = (RAIZ.parent / ".github/workflows/servidor.yml").read_text(encoding="utf-8")
    assert "needs: pruebas" in s and "refs/heads/main" in s and "pull_request" not in s
    assert "StrictHostKeyChecking=yes" in s
    for accion in re.findall(r"uses: (\S+)", s):
        assert re.fullmatch(r"[\w/-]+@[0-9a-f]{40}", accion), accion


def test_las_copias_no_acaban_en_icloud_ni_sin_comprobar():
    traer = (DESPLIEGUE / "traer_copias.sh").read_text(encoding="utf-8")
    assert "Mobile Documents" in traer
    copia = (DESPLIEGUE / "copia_seguridad.sh").read_text(encoding="utf-8")
    assert copia.index("pg_restore --list") < copia.index("-delete")  # no borra si la nueva falla
    assert "umask 077" in copia


def test_el_cortafuegos_y_caddy_conocen_las_mismas_redes_de_cloudflare():
    caddy = (RAIZ / "caddy/Caddyfile").read_text(encoding="utf-8")
    s = (DESPLIEGUE / "solo_cloudflare.sh").read_text(encoding="utf-8")
    redes = re.search(r"trusted_proxies static (.*)", caddy).group(1).split()
    cortafuegos = " ".join(re.findall(r'^REDES[46]="(.*)"', s, flags=re.M)).split()
    assert sorted(redes) == sorted(cortafuegos) and len(redes) == 22
    assert "-j DROP" in s and "22/tcp" not in s  # no toca el SSH
