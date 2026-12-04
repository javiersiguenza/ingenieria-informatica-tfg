# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Estado de la máquina y de los servicios para la página de Inicio.

Todo es de solo lectura y sin privilegios: dentro del contenedor, /proc/meminfo, /proc/loadavg
y /proc/uptime describen la máquina entera (Docker no los aísla) y el disco raíz del contenedor
está en el disco del VPS. La caducidad del certificado se lee del propio Caddy por la red interna.
"""

import os
import shutil
import socket
import ssl
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from datetime import UTC, datetime
from pathlib import Path

from cryptography import x509
from sqlalchemy import Engine, text

ARRANQUE = time.time()


@dataclass(frozen=True)
class Servicio:
    nombre: str
    estado: str  # ok, caido, sin_vigilar
    detalle: str
    ms: int | None = None


@dataclass(frozen=True)
class Recursos:
    cpus: int
    carga: tuple[float, float, float] | None
    memoria_total: int | None
    memoria_libre: int | None
    disco_total: int
    disco_usado: int
    encendido_s: float | None

    @property
    def memoria_pct(self) -> float | None:
        if not self.memoria_total or self.memoria_libre is None:
            return None
        return 100 * (1 - self.memoria_libre / self.memoria_total)

    @property
    def disco_pct(self) -> float:
        return 100 * self.disco_usado / self.disco_total if self.disco_total else 0

    @property
    def carga_pct(self) -> float | None:
        return None if self.carga is None else 100 * self.carga[0] / max(self.cpus, 1)


@dataclass(frozen=True)
class Copia:
    nombre: str
    bytes: int
    fecha: datetime


def _leer(ruta: str) -> str | None:
    try:
        return Path(ruta).read_text()
    except OSError:
        return None


def recursos() -> Recursos:
    meminfo = _leer("/proc/meminfo") or ""
    valores = {}
    for linea in meminfo.splitlines():
        clave, _, resto = linea.partition(":")
        if resto.strip().endswith("kB"):
            valores[clave] = int(resto.split()[0]) * 1024
    carga = _leer("/proc/loadavg")
    encendido = _leer("/proc/uptime")
    disco = shutil.disk_usage("/")
    return Recursos(
        cpus=os.cpu_count() or 1,
        carga=tuple(float(x) for x in carga.split()[:3]) if carga else None,
        memoria_total=valores.get("MemTotal"),
        memoria_libre=valores.get("MemAvailable"),
        disco_total=disco.total,
        disco_usado=disco.used,
        encendido_s=float(encendido.split()[0]) if encendido else None,
    )


def muestra_cpu() -> tuple[int, int] | None:
    """(tiempo total, tiempo ocioso) de todos los núcleos, de /proc/stat. El uso de CPU es la
    diferencia entre dos muestras."""
    linea = (_leer("/proc/stat") or "").partition("\n")[0].split()
    if len(linea) < 5 or linea[0] != "cpu":
        return None
    valores = [int(v) for v in linea[1:]]
    ocioso = valores[3] + (valores[4] if len(valores) > 4 else 0)  # idle + iowait
    return sum(valores), ocioso


def uso_cpu(antes: tuple[int, int] | None, ahora: tuple[int, int] | None) -> float | None:
    if not antes or not ahora or ahora[0] <= antes[0]:
        return None
    total, ocioso = ahora[0] - antes[0], ahora[1] - antes[1]
    return max(0.0, min(100.0, 100 * (1 - ocioso / total)))


def _cronometro(funcion) -> Servicio:
    inicio = time.perf_counter()
    nombre = getattr(funcion, "nombre", funcion.__name__)
    try:
        _, detalle = funcion()
        estado = "ok"
    except Exception as error:  # noqa: BLE001 — cualquier fallo es «caído»
        detalle, estado = type(error).__name__, "caido"
    return Servicio(nombre, estado, detalle, int((time.perf_counter() - inicio) * 1000))


def _http(nombre: str, url: str):
    def comprobar():
        with urllib.request.urlopen(url, timeout=2) as respuesta:  # noqa: S310 — URL del .env
            return nombre, f"HTTP {respuesta.status}"

    comprobar.nombre = nombre
    return comprobar


def caducidad_certificado(destino: str, dominio: str) -> datetime:
    """Fecha de caducidad del certificado que sirve Caddy para el dominio. Sin verificar la
    cadena: solo se lee la fecha del certificado propio (en local es de la autoridad de Caddy)."""
    host, _, puerto = destino.rpartition(":")
    contexto = ssl.create_default_context()
    contexto.check_hostname = False
    contexto.verify_mode = ssl.CERT_NONE
    with socket.create_connection((host, int(puerto)), timeout=2) as conexion:
        with contexto.wrap_socket(conexion, server_hostname=dominio) as tls:
            der = tls.getpeercert(binary_form=True)
    return x509.load_der_x509_certificate(der).not_valid_after_utc


def servicios(motor: Engine, url_api: str, url_grafana: str, caddy: str, dominio: str):
    """Comprueba los servicios en paralelo (2 s como mucho cada uno). Devuelve la lista y la
    caducidad del certificado (None si no se vigila o no se pudo leer)."""

    def postgres():
        with motor.connect() as conexion:
            version = conexion.execute(text("SHOW server_version")).scalar_one()
        return "PostgreSQL", f"versión {version.split()[0]}"

    def tls():
        caduca = caducidad_certificado(caddy, dominio)
        return "Caddy (HTTPS)", caduca.isoformat()

    postgres.nombre, tls.nombre = "PostgreSQL", "Caddy (HTTPS)"
    tareas = [postgres]
    sin_vigilar = []
    for nombre, url in (("API", url_api and f"{url_api}/v1/salud"),
                        ("Grafana", url_grafana and f"{url_grafana}/api/health")):
        if url:
            tareas.append(_http(nombre, url))
        else:
            sin_vigilar.append(Servicio(nombre, "sin_vigilar", "sin configurar"))
    if caddy and dominio:
        tareas.append(tls)
    else:
        sin_vigilar.append(Servicio("Caddy (HTTPS)", "sin_vigilar", "sin configurar"))
    with ThreadPoolExecutor(max_workers=len(tareas)) as grupo:
        resultados = list(grupo.map(_cronometro, tareas))
    caducidad = None
    salida = []
    for servicio in resultados:
        if servicio.nombre == "Caddy (HTTPS)" and servicio.estado == "ok":
            caducidad = datetime.fromisoformat(servicio.detalle)
            servicio = Servicio(servicio.nombre, "ok", "certificado válido", servicio.ms)
        salida.append(servicio)
    return salida + sin_vigilar, caducidad


def copias(directorio: str) -> list[Copia] | None:
    """Copias nocturnas de la base de datos (copia_seguridad.sh), de la más reciente a la más
    antigua. None si no hay directorio configurado o no se puede leer."""
    if not directorio:
        return None
    try:
        ficheros = [f for f in Path(directorio).glob("plataforma-*.dump") if f.is_file()]
        lista = [
            Copia(f.name, f.stat().st_size, datetime.fromtimestamp(f.stat().st_mtime, UTC))
            for f in ficheros
        ]
    except OSError:
        return None
    return sorted(lista, key=lambda c: c.fecha, reverse=True)
