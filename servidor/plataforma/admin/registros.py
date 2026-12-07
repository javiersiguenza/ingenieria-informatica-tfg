# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Consulta de los registros guardados en Loki (A05) y resumen de seguridad y errores (A06).

El panel solo lee: construye la consulta LogQL a partir de filtros cerrados (servicio, nivel,
intervalo) y de un texto libre que se escapa, y nunca reenvía a Loki una consulta escrita por el
navegador. Si Loki no está o no responde, las páginas lo dicen y el resto del panel sigue igual.
"""

import json
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field
from datetime import UTC, datetime

SERVICIOS = ("api", "admin", "caddy", "grafana", "postgres", "migraciones", "loki", "alloy")
NIVELES = {"todos": "Todo", "avisos": "Avisos y errores", "errores": "Solo errores"}
INTERVALOS = {15: "15 minutos", 60: "1 hora", 360: "6 horas", 1440: "24 horas", 10080: "7 días"}
# Consultas guardadas: nombre → filtros del visor.
GUARDADAS = (
    ("Errores de la API", {"servicio": "api", "nivel": "errores", "minutos": 1440}),
    ("Peticiones limitadas (429)", {"servicio": "api", "q": '"estado":429', "minutos": 1440}),
    ("Inicios de sesión fallidos", {"servicio": "api", "q": "inicio_fallido", "minutos": 1440}),
    ("Rutas inexistentes en Caddy", {"servicio": "caddy", "q": '"status":404', "minutos": 1440}),
    ("Arranques de la API", {"servicio": "api", "q": "Uvicorn running", "minutos": 10080}),
)
LIMITE = 300
_FILTRO_NIVEL = {
    # Las líneas de la API y del panel llevan «nivel»; las de acceso de Caddy, «status».
    "avisos": ' | json nivel="nivel", status="status" | nivel=~"aviso|error" or status=~"[45].."',
    "errores": ' | json nivel="nivel", status="status" | nivel="error" or status=~"5.."',
}


class LokiNoDisponible(Exception):
    pass


def _pedir(base: str, ruta: str, parametros: dict[str, str], espera_s: float = 6.0) -> dict:
    direccion = f"{base.rstrip('/')}{ruta}?{urllib.parse.urlencode(parametros)}"
    try:
        with urllib.request.urlopen(direccion, timeout=espera_s) as respuesta:  # noqa: S310
            return json.load(respuesta)["data"]
    except (OSError, ValueError, KeyError) as error:
        raise LokiNoDisponible(str(error)) from None


def _cadena(texto: str) -> str:
    """Literal de cadena de LogQL (entre comillas dobles)."""
    return '"' + texto.replace("\\", "\\\\").replace('"', '\\"') + '"'


def selector(servicio: str) -> str:
    return f'{{servicio="{servicio}"}}' if servicio in SERVICIOS else '{servicio=~".+"}'


def consulta(servicio: str = "", nivel: str = "todos", texto: str = "") -> str:
    logql = selector(servicio)
    texto = texto.strip()[:120]
    if texto:
        logql += f" |= {_cadena(texto)}"
    return logql + _FILTRO_NIVEL.get(nivel, "")


@dataclass
class Linea:
    momento: datetime
    servicio: str
    nivel: str  # info, aviso, error
    resumen: str
    id_peticion: str | None = None
    ip: str | None = None
    extras: dict[str, str] = field(default_factory=dict)


def _nivel_de_estado(estado) -> str:
    try:
        estado = int(estado)
    except (TypeError, ValueError):
        return "info"
    return "error" if estado >= 500 else "aviso" if estado >= 400 else "info"


def interpretar(momento: datetime, servicio: str, texto: str) -> Linea:
    """Convierte una línea guardada en lo que enseña el visor. Las de la API, el panel y Caddy son
    JSON; las de PostgreSQL, Grafana y el resto, texto."""
    try:
        datos = json.loads(texto)
    except ValueError:
        datos = None
    if not isinstance(datos, dict):
        mayusculas = texto.upper()
        nivel = ("error" if any(p in mayusculas for p in ("ERROR", "FATAL", "PANIC"))
                 else "aviso" if "WARN" in mayusculas else "info")
        return Linea(momento, servicio, nivel, texto[:400])
    if datos.get("evento") == "peticion":
        duracion = f" · {datos['ms']} ms" if "ms" in datos else ""
        return Linea(
            momento, servicio, datos.get("nivel", "info"),
            f"{datos.get('metodo', '')} {datos.get('ruta', '')} → {datos.get('estado', '')}"
            f"{duracion}",
            id_peticion=datos.get("id_peticion"), ip=datos.get("ip"),
            extras={k: str(datos[k]) for k in ("codigo", "suceso", "email_hash") if k in datos},
        )
    peticion = datos.get("request")
    if isinstance(peticion, dict) and "status" in datos:  # registro de accesos de Caddy
        ms = round(float(datos.get("duration", 0)) * 1000)
        ruta = str(peticion.get("uri", "")).split("?", 1)[0]  # sin parámetros de consulta
        return Linea(
            momento, servicio, _nivel_de_estado(datos["status"]),
            f"{peticion.get('method', '')} {ruta[:160]} → {datos['status']} · {ms} ms",
            id_peticion=datos.get("id_peticion"), ip=peticion.get("client_ip"),
        )
    nivel = str(datos.get("nivel") or datos.get("level") or "info").lower()
    nivel = {"warn": "aviso", "warning": "aviso"}.get(nivel, nivel)
    mensaje = datos.get("msg") or datos.get("evento") or texto
    return Linea(momento, servicio, nivel if nivel in ("aviso", "error") else "info",
                 str(mensaje)[:400])


def lineas(base: str, servicio: str, nivel: str, texto: str, minutos: int,
           ahora: datetime | None = None) -> list[Linea]:
    """Las últimas líneas que cumplen los filtros, de la más reciente a la más antigua."""
    fin = ahora or datetime.now(UTC)
    fin_ns = int(fin.timestamp() * 1e9)
    datos = _pedir(base, "/loki/api/v1/query_range", {
        "query": consulta(servicio, nivel, texto),
        "start": str(fin_ns - minutos * 60 * 10**9),
        "end": str(fin_ns),
        "limit": str(LIMITE),
        "direction": "backward",
    })
    salida = []
    for flujo in datos.get("result", []):
        nombre = flujo.get("stream", {}).get("servicio", "?")
        for marca, texto_linea in flujo.get("values", []):
            salida.append(interpretar(datetime.fromtimestamp(int(marca) / 1e9, UTC), nombre,
                                      texto_linea))
    salida.sort(key=lambda linea: linea.momento, reverse=True)
    return salida[:LIMITE]


def _vector(base: str, logql: str) -> list[tuple[dict[str, str], float]]:
    datos = _pedir(base, "/loki/api/v1/query", {"query": logql})
    return sorted(((r.get("metric", {}), float(r["value"][1])) for r in datos.get("result", [])),
                  key=lambda par: par[1], reverse=True)


def _cuenta(base: str, minutos: int, campo: str, filtro: str, servicio: str = "api"):
    campos = {campo, *(parte.split("=")[0].split("~")[0].strip() for parte in filtro.split(" or "))}
    extraer = ", ".join(f'{c}="{c}"' for c in sorted(campos))
    logql = (f"sum by ({campo}) (count_over_time({selector(servicio)} | json {extraer} "
             f"| {filtro} [{minutos}m]))")
    return [(etiquetas.get(campo, ""), int(valor)) for etiquetas, valor in _vector(base, logql)]


def resumen_de_seguridad(base: str, minutos: int) -> dict:
    """Cifras de la página «Seguridad y errores» en el intervalo. Todas salen de las líneas de la
    API (plataforma.registro) y del registro de accesos de Caddy."""
    peticion = 'evento="peticion"'
    por_estado = _cuenta(base, minutos, "estado", peticion)
    latencia = {}
    for nombre, cuantil in (("p50", 0.5), ("p95", 0.95)):
        valores = _vector(base, (
            f"quantile_over_time({cuantil}, {selector('api')} | json ms=\"ms\", "
            f'evento="evento" | {peticion} | unwrap ms [{minutos}m]) by (servicio)'))
        latencia[nombre] = round(valores[0][1], 1) if valores else None
    clases = {"2xx": 0, "3xx": 0, "4xx": 0, "5xx": 0}
    for estado, n in por_estado:
        clave = f"{estado[:1]}xx"
        if clave in clases:
            clases[clave] += n
    return {
        "total": sum(n for _, n in por_estado),
        "clases": clases,
        "latencia": latencia,
        "errores_por_ruta": _cuenta(base, minutos, "ruta", 'estado=~"5.."')[:10],
        "limites_por_ruta": _cuenta(base, minutos, "ruta", 'estado="429"')[:10],
        "limites_por_ip": _cuenta(base, minutos, "ip", 'estado="429"')[:10],
        "fallidos_por_ip": _cuenta(base, minutos, "ip", 'suceso="inicio_fallido"')[:10],
        "fallidos_por_cuenta": _cuenta(base, minutos, "email_hash",
                                       'suceso="inicio_fallido"')[:10],
        "cuentas_limitadas": _cuenta(base, minutos, "email_hash",
                                     'suceso="cuenta_limitada"')[:10],
        "refrescos_reutilizados": _cuenta(base, minutos, "ip",
                                          'suceso="refresco_reutilizado"')[:10],
        "caddy_rechazos": _cuenta(base, minutos, "status", 'status=~"[45].."', "caddy")[:10],
    }
