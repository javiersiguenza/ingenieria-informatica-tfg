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
    for malo in ("", "sin-punto", "con espacio.es", "x.es;rm", "-a.es"):
        assert _generar_env(tmp_path / "otro", malo)[0].returncode != 0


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
    for regla in ("PasswordAuthentication no", "PermitRootLogin no", "KbdInteractiveAuthentication no"):
        assert regla in s
    assert "sshd -t" in s.split("systemctl reload ssh")[0]  # se valida antes de recargar
    abiertos = re.findall(r"^ufw (?:allow|limit) (\S+)", s, flags=re.M)
    assert abiertos == ["22/tcp", "80/tcp", "443/tcp"]
    assert "ufw default deny incoming" in s
    assert "authorized_keys" in s.split("PasswordAuthentication no")[0]  # no deja sin acceso


def test_el_despliegue_no_copia_secretos_ni_pruebas():
    s = (DESPLIEGUE / "desplegar.sh").read_text(encoding="utf-8")
    orden = s[s.index("rsync -rlt") :].split('"$SERVIDOR/"')[0]
    for excluido in (".env", ".env.*", "tests/", ".venv/", "raiz.crt"):
        assert f"--exclude='{excluido}'" in orden
    assert "--delete-excluded" not in orden  # borraría el .env del VPS
    assert orden.index("--include='.env.ejemplo'") < orden.index("--exclude='.env.*'")


def test_las_copias_no_acaban_en_icloud_ni_sin_comprobar():
    traer = (DESPLIEGUE / "traer_copias.sh").read_text(encoding="utf-8")
    assert "Mobile Documents" in traer
    copia = (DESPLIEGUE / "copia_seguridad.sh").read_text(encoding="utf-8")
    assert copia.index("pg_restore --list") < copia.index("-delete")  # no borra si la nueva falla
    assert "umask 077" in copia
