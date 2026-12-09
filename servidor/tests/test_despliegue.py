# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Despliegue en el VPS (S06): lo que se puede comprobar sin el VPS.

El bastionado real (cortafuegos, SSH, actualizaciones) solo se comprueba en la máquina; aquí se
mira que los scripts son válidos, que el .env que genera generar_env.sh basta para levantar la
composición con los ajustes del VPS, que estos solo añaden IPv6 a la red de Caddy y registros en
journald, y los plazos y la purga de S09.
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
    for clave in ("POSTGRES_PASSWORD", "API_BD_CLAVE", "GRAFANA_BD_CLAVE", "GRAFANA_ADMIN_CLAVE",
                  "ADMIN_BD_CLAVE"):
        assert re.fullmatch(r"[0-9a-f]{40,}", v[clave]), clave  # sin caracteres especiales (URL)
    assert len(v["JWT_SECRETO"]) >= 64
    # La clave del panel es una clave Fernet válida (32 bytes en base64 url-safe).
    from plataforma.admin import seguridad

    assert seguridad.descifrar(v["ADMIN_CLAVE_CIFRADO"],
                               seguridad.cifrar(v["ADMIN_CLAVE_CIFRADO"], "x")) == "x"
    assert len({v[c] for c in v if "CLAVE" in c or "PASSWORD" in c}) == 6  # todas distintas
    # Ningún secreto sale por pantalla salvo la contraseña de la web de Grafana.
    for clave in ("POSTGRES_PASSWORD", "API_BD_CLAVE", "GRAFANA_BD_CLAVE", "JWT_SECRETO",
                  "ADMIN_BD_CLAVE", "ADMIN_CLAVE_CIFRADO"):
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


def test_los_ajustes_del_vps_solo_tocan_la_red_de_caddy_los_registros_y_las_copias(tmp_path):
    if shutil.which("docker") is None or _docker("compose", "version").returncode != 0:
        pytest.skip("Sin Docker Compose")
    _, destino = _generar_env(tmp_path)

    def resolver(ficheros):
        r = _docker("compose", "--env-file", str(destino), "config", "--format", "json",
                    entorno={"COMPOSE_FILE": ficheros})  # fmt: skip
        assert r.returncode == 0, r.stderr
        return json.loads(r.stdout)

    base, vps = resolver("compose.yml"), resolver("compose.yml:compose.vps.yml")
    # El recolector de registros solo existe en el VPS, donde los registros van a journald (A05):
    # lee el diario del sistema en solo lectura, no publica puertos y solo ve a Loki.
    alloy = vps["services"].pop("alloy")
    assert alloy["image"].startswith("grafana/alloy:v") and "ports" not in alloy
    assert set(alloy["networks"]) == {"registros"} and alloy["read_only"] is True
    assert alloy["cap_drop"] == ["ALL"] and "--disable-reporting" in alloy["command"]
    # La única capacidad es la que necesita para escribir en su volumen.
    assert alloy["cap_add"] == ["DAC_OVERRIDE"]
    montajes = {m["target"]: m for m in alloy["volumes"]}
    for ruta in ("/var/log/journal", "/etc/machine-id", "/etc/alloy/config.alloy"):
        assert montajes[ruta]["read_only"] is True, ruta
    assert vps["volumes"].pop("datos_alloy")
    assert vps["services"].keys() == base["services"].keys()
    for nombre, servicio in vps["services"].items():
        # Todos en journald y sin las opciones de json-file, que Docker rechazaría (S09).
        esperado = {"driver": "journald", "options": {"tag": "{{.Name}}"}}
        assert servicio["logging"] == esperado, nombre
        base["services"][nombre].pop("logging")
        servicio.pop("logging")
    assert vps["networks"]["frontal"].pop("enable_ipv6") is True
    # El panel lee las copias nocturnas (solo lectura) con el usuario dueño de la carpeta.
    panel = vps["services"]["admin"]
    assert panel.pop("user") == "1000:1000"
    assert panel["environment"].pop("ADMIN_DIR_COPIAS") == "/copias"
    assert panel["environment"].pop("ADMIN_DIR_ESTADO") == "/estado"
    assert panel["environment"].pop("ADMIN_DIR_PETICIONES") == "/peticiones"
    montaje = panel.pop("volumes")
    # Solo escribe en la carpeta de peticiones (A07); copias e historiales, en solo lectura.
    assert [(m["source"], m["target"], m.get("read_only", False)) for m in montaje] == [
        ("/var/backups/plataforma", "/copias", True),
        ("/var/lib/plataforma/estado", "/estado", True),
        ("/var/lib/plataforma/peticiones", "/peticiones", False),
    ]
    for config in (base, vps):
        config.pop("x-registro", None)
    assert vps == base


def test_los_registros_con_ip_no_llegan_a_30_dias():
    journald = (DESPLIEGUE / "journald-conservacion.conf").read_text(encoding="utf-8")
    s = (DESPLIEGUE / "conservacion.sh").read_text(encoding="utf-8")
    dias = int(re.search(r"^DIAS=(\d+)$", s, flags=re.M).group(1))
    assert f"MaxRetentionSec={dias}day" in journald and "MaxFileSec=1day" in journald
    # Se borra por la fecha de la primera línea del fichero, una vez al día: un día de margen.
    assert dias + 1 < 30 and "MAXIMO=30" in s
    assert s.index("journalctl --rotate") < s.index("--vacuum-time")  # el activo no se borra
    timer = (DESPLIEGUE / "plataforma-conservacion.timer").read_text(encoding="utf-8")
    assert "OnCalendar=*-*-* " in timer and "Persistent=true" in timer


def _purgar(tmp_path, respuesta, falla_copia=False):
    """Ejecuta purgar_metricas.sh con un docker falso que apunta lo que se le pide."""
    (tmp_path / "bin").mkdir()
    (tmp_path / "copias").mkdir()
    (tmp_path / "copias/plataforma-20200101-000000.dump").write_text("con métricas")
    docker = tmp_path / "bin/docker"
    docker.write_text(
        '#!/bin/sh\necho "$*" >>"$REGISTRO"\n'
        + ('case "$*" in *pg_dump*) exit 1;; esac\n' if falla_copia else "")
        + 'case "$*" in *pg_dump*) echo volcado;; *"purga agregar"*) echo medida;; esac\n'
    )
    docker.chmod(0o755)
    (tmp_path / ".env").write_text("DOMINIO=x.example\nMETRICAS_CERRADAS=0\nULTIMA=1")
    (tmp_path / "compose.yml").write_text("")
    (tmp_path / "despliegue").symlink_to(DESPLIEGUE)
    resultado = subprocess.run(
        ["bash", "despliegue/purgar_metricas.sh"], cwd=tmp_path, input=respuesta + "\n",
        capture_output=True, text=True, timeout=30,
        env={"HOME": str(tmp_path), "PATH": f"{tmp_path}/bin:/usr/bin:/bin",
             "COPIAS": str(tmp_path / "copias"), "REGISTRO": str(tmp_path / "ordenes")},
    )  # fmt: skip
    return resultado, (tmp_path / "ordenes").read_text(), list((tmp_path / "copias").iterdir())


def test_la_purga_sin_confirmar_no_cambia_nada(tmp_path):
    resultado, ordenes, copias = _purgar(tmp_path, "sí")
    assert resultado.returncode != 0 and "purga purgar" not in ordenes and len(copias) == 1
    assert "METRICAS_CERRADAS=0" in (tmp_path / ".env").read_text()


def test_la_purga_cierra_agrega_borra_y_sustituye_las_copias(tmp_path):
    resultado, ordenes, copias = _purgar(tmp_path, "purgar")
    assert resultado.returncode == 0, resultado.stderr
    pasos = ["purga contar", "up -d --wait", "purga agregar", "purga purgar --confirmar", "pg_dump"]
    assert [ordenes.index(p) for p in pasos] == sorted(ordenes.index(p) for p in pasos)
    env = (tmp_path / ".env").read_text().splitlines()
    assert env == ["DOMINIO=x.example", "ULTIMA=1", "METRICAS_CERRADAS=1"]
    assert len(copias) == 1 and copias[0].name != "plataforma-20200101-000000.dump"
    assert len(list(tmp_path.glob("resultados_agregados-*.csv"))) == 1


def test_si_la_copia_nueva_falla_no_se_borran_las_anteriores(tmp_path):
    resultado, _, copias = _purgar(tmp_path, "purgar", falla_copia=True)
    assert resultado.returncode != 0 and len(copias) == 1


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
