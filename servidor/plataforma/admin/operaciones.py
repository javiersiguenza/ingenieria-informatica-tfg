# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Operaciones (A07): copias de seguridad, despliegues, recepción de métricas y simulación de la
purga con la que se cierra la evaluación.

El panel no ejecuta nada en la máquina. Lee dos historiales que escriben los scripts del
servidor (copia_seguridad.sh y recibir_despliegue.sh), montados en solo lectura, y para pedir una
copia deja un fichero vacío en la única carpeta en la que puede escribir; una unidad de systemd
lanza la copia cuando aparece. La purga solo se simula: se cuenta lo que se borraría y lo que se
conservaría, sin cambiar nada. La de verdad sigue siendo despliegue/purgar_metricas.sh.
"""

import json
import os
import re
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from pathlib import Path

from fastapi import APIRouter, Request
from fastapi.responses import HTMLResponse
from sqlalchemy import text
from sqlalchemy.orm import Session

from plataforma.admin import consultas, sistema
from plataforma.admin.rutas import auditar_accion
from plataforma.admin.web import BD, Admin, Ajustes, Formulario, pagina, volver
from plataforma.purga import TABLAS

rutas = APIRouter()

MAX_LINEAS = 50
ORIGENES = {"nocturna": "Nocturna", "panel": "Pedida desde el panel",
            "despliegue": "Antes de un despliegue", "manual": "A mano"}
# Lo mismo que aplica la unidad de systemd que atiende la petición.
ESPERA_ENTRE_COPIAS = timedelta(minutes=5)
# Una petición que sigue ahí pasado este tiempo es que nadie la atiende.
PETICION_ATASCADA = timedelta(minutes=3)
_VERSION = re.compile(r"[0-9a-f]{40}")
_FICHERO = re.compile(r"plataforma-\d{8}-\d{6}\.dump")


@dataclass(frozen=True)
class CopiaHecha:
    fecha: datetime
    origen: str
    resultado: str  # ok, fallo
    fichero: str
    bytes: int
    segundos: int
    restauracion: str  # ok, fallo, omitida
    tablas: int


@dataclass(frozen=True)
class Despliegue:
    version: str
    anterior: str
    inicio: datetime
    fin: datetime
    resultado: str  # ok, revertido, fallo

    @property
    def segundos(self) -> int:
        return max(int((self.fin - self.inicio).total_seconds()), 0)


def _momento(valor) -> datetime:
    momento = datetime.fromisoformat(str(valor).replace("Z", "+00:00"))
    return momento if momento.tzinfo else momento.replace(tzinfo=UTC)


def _lineas(directorio: str, nombre: str) -> list[dict] | None:
    """Últimas líneas JSON de un historial, de la más reciente a la más antigua. None si no hay
    carpeta configurada o no se puede leer; lista vacía si el fichero aún no existe."""
    if not directorio:
        return None
    fichero = Path(directorio) / nombre
    try:
        if not fichero.exists():
            return [] if Path(directorio).is_dir() else None
        texto = fichero.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return None
    salida = []
    for linea in reversed(texto.splitlines()[-MAX_LINEAS:]):
        try:
            dato = json.loads(linea)
        except ValueError:
            continue
        if isinstance(dato, dict):
            salida.append(dato)
    return salida


def copias_hechas(directorio: str) -> list[CopiaHecha] | None:
    """Historial de copias. Una línea que no tenga la forma esperada se ignora: lo escribe un
    script de la máquina, pero lo que se muestra en el panel se valida igual."""
    lineas = _lineas(directorio, "copias.jsonl")
    if lineas is None:
        return None
    salida = []
    for d in lineas:
        try:
            fichero = str(d.get("fichero", ""))
            copia = CopiaHecha(
                fecha=_momento(d["fecha"]),
                origen=d["origen"] if d.get("origen") in ORIGENES else "manual",
                resultado="ok" if d["resultado"] == "ok" else "fallo",
                fichero=fichero if _FICHERO.fullmatch(fichero) else "",
                bytes=int(d.get("bytes", 0)),
                segundos=int(d.get("segundos", 0)),
                restauracion=d.get("restauracion")
                if d.get("restauracion") in ("ok", "fallo") else "omitida",
                tablas=int(d.get("tablas", 0)),
            )
        except (KeyError, TypeError, ValueError):
            continue
        salida.append(copia)
    return salida


def despliegues(directorio: str) -> list[Despliegue] | None:
    lineas = _lineas(directorio, "despliegues.jsonl")
    if lineas is None:
        return None
    salida = []
    for d in lineas:
        try:
            version, anterior = str(d["version"]), str(d.get("anterior", ""))
            if not _VERSION.fullmatch(version):
                continue
            salida.append(Despliegue(
                version=version,
                anterior=anterior if _VERSION.fullmatch(anterior) else "",
                inicio=_momento(d["inicio"]),
                fin=_momento(d["fin"]),
                resultado=d["resultado"] if d.get("resultado") in ("ok", "revertido") else "fallo",
            ))
        except (KeyError, TypeError, ValueError):
            continue
    return salida


def peticion_pendiente(directorio: str) -> datetime | None:
    """Momento en que se pidió la copia que aún no se ha atendido, o None."""
    if not directorio:
        return None
    try:
        return datetime.fromtimestamp((Path(directorio) / "copia").stat().st_mtime, UTC)
    except OSError:
        return None


def pedir_copia(directorio: str) -> bool:
    """Deja la petición. False si ya había una. El fichero va vacío: quien lo atiende no lee
    su contenido."""
    try:
        os.close(os.open(Path(directorio) / "copia", os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600))
    except FileExistsError:
        return False
    return True


def alertas(ajustes, ahora: datetime | None = None) -> list[tuple[str, str]]:
    """Alertas de Inicio que salen de los historiales."""
    ahora = ahora or datetime.now(UTC)
    salida = []
    hechas = copias_hechas(ajustes.dir_estado)
    if hechas:
        if hechas[0].resultado != "ok":
            salida.append(("peligro", "La última copia de seguridad falló."))
        elif hechas[0].restauracion == "fallo":
            salida.append(("peligro", "La última copia no superó la restauración de prueba."))
    desplegados = despliegues(ajustes.dir_estado)
    if desplegados and desplegados[0].resultado != "ok":
        texto = ("El último despliegue falló y se volvió a la versión anterior."
                 if desplegados[0].resultado == "revertido" else "El último despliegue falló.")
        salida.append(("peligro", texto))
    pedida = peticion_pendiente(ajustes.dir_peticiones)
    if pedida and ahora - pedida > PETICION_ATASCADA:
        salida.append(("atencion", "Hay una copia pedida desde el panel que nadie atiende."))
    return salida


_AGREGADOS = """
SELECT coalesce(e.nombre, 'Sin escenario') AS escenario, s.resultado, count(*) AS n,
       avg(s.duracion_ms)::float8 AS media,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY s.duracion_ms) AS mediana,
       max(s.duracion_ms) AS maximo
FROM sesion_busqueda s
JOIN dispositivo d ON d.id = s.dispositivo_id
LEFT JOIN escenario e ON e.id = s.escenario_id
WHERE s.motivo_exclusion IS NULL AND d.modelo <> 'simulado'
GROUP BY 1, 2 ORDER BY 1, 2
"""
_SE_CONSERVA = {"cuenta": "Cuentas", "objeto_personal": "Objetos personales",
                "escenario": "Escenarios", "auditoria": "Entradas de la auditoría"}
_SE_BORRA = {"dispositivo": "Instalaciones", "sesion_busqueda": "Búsquedas", "evento": "Eventos"}
assert tuple(_SE_BORRA) == TABLAS  # la simulación cuenta lo mismo que borra plataforma.purga


def simulacion(bd: Session, ajustes) -> dict:
    """Qué haría hoy la purga del cierre de la evaluación, sin cambiar nada. Solo consultas de
    lectura con el usuario del panel, que no tiene permiso para vaciar esas tablas."""

    def contar(tabla: str) -> int:
        return bd.execute(text(f"SELECT count(*) FROM {tabla}")).scalar_one()

    apartadas = bd.execute(text(
        "SELECT count(*) FROM sesion_busqueda WHERE motivo_exclusion IS NOT NULL")).scalar_one()
    progreso = consultas.progreso_evaluacion(bd)
    kpis = consultas.kpis(bd)
    copias = sistema.copias(ajustes.dir_copias)
    pendientes = []
    if progreso["validas"] < ajustes.objetivo_busquedas:
        pendientes.append(f"La evaluación va por {progreso['validas']} búsquedas válidas de "
                          f"{ajustes.objetivo_busquedas}.")
    if kpis["sospechosas"]:
        pendientes.append(f"Quedan {kpis['sospechosas']} búsquedas sospechosas sin revisar: "
                          "las que no se aparten entrarán en los agregados.")
    return {
        "se_borra": [(nombre, contar(tabla)) for tabla, nombre in _SE_BORRA.items()],
        "se_conserva": [(nombre, contar(tabla)) for tabla, nombre in _SE_CONSERVA.items()],
        "agregados": list(bd.execute(text(_AGREGADOS)).mappings()),
        "apartadas": apartadas,
        "copias": None if copias is None else len(copias),
        "pendientes": pendientes,
    }


@rutas.get("/operaciones", response_class=HTMLResponse)
def ver_operaciones(request: Request, admin: Admin, bd: BD, ajustes: Ajustes):
    ficheros = sistema.copias(ajustes.dir_copias)
    hechas = copias_hechas(ajustes.dir_estado)
    # Cada fichero con lo que el historial sabe de él (las copias anteriores al historial y las
    # que ya caducaron no coinciden; los intentos fallidos no dejan fichero).
    por_fichero = {c.fichero: c for c in hechas or [] if c.fichero}
    fallidas = [c for c in hechas or [] if c.resultado != "ok"][:5]
    return pagina(
        request,
        "operaciones.html",
        ficheros=ficheros,
        por_fichero=por_fichero,
        fallidas=fallidas,
        ultima=hechas[0] if hechas else None,
        sin_historial=hechas is None,
        origenes=ORIGENES,
        pedida=peticion_pendiente(ajustes.dir_peticiones),
        se_puede_pedir=bool(ajustes.dir_peticiones),
        despliegues=despliegues(ajustes.dir_estado),
        cerrada=consultas.recepcion_cerrada(bd),
        purga=simulacion(bd, ajustes),
    )


@rutas.post("/operaciones/copia")
def pedir_una_copia(request: Request, admin: Admin, datos: Formulario, bd: BD, ajustes: Ajustes):
    if not ajustes.dir_peticiones or not Path(ajustes.dir_peticiones).is_dir():
        return volver("/operaciones", error="sin_peticiones")
    ficheros = sistema.copias(ajustes.dir_copias)
    if ficheros and datetime.now(UTC) - ficheros[0].fecha < ESPERA_ENTRE_COPIAS:
        return volver("/operaciones", error="copia_reciente")
    try:
        nueva = pedir_copia(ajustes.dir_peticiones)
    except OSError:
        return volver("/operaciones", error="sin_peticiones")
    if not nueva:
        return volver("/operaciones", error="copia_pendiente")
    auditar_accion(bd, request, admin, "copia_pedir")
    bd.commit()
    return volver("/operaciones", aviso="copia_pedida")
