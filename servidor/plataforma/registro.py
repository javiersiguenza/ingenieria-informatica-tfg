# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Registro estructurado (A05): una línea JSON por petición en la salida estándar.

Cada línea lleva el momento, el nivel, el identificador de la petición (el que pone Caddy en
X-Request-ID, para enlazarla con su registro de accesos), el método, la ruta como plantilla (sin
identificadores), el estado, la duración y la IP. Una ruta puede añadir campos con «anotar»: el
código del error, un suceso o el resumen del email de un inicio de sesión fallido.

Nunca se escriben cuerpos, cabeceras, tokens, contraseñas ni emails. La IP es un dato personal:
estas líneas caducan con el resto de los registros (S09, 28 días).
"""

import hashlib
import hmac
import json
import re
import sys
import time
import uuid
from datetime import UTC, datetime

from starlette.requests import Request

_ID_VALIDO = re.compile(r"^[0-9A-Za-z-]{8,64}$")
# Comprobaciones de salud de los contenedores y ficheros estáticos: solo se anotan si fallan.
_SIN_INTERES = ("/v1/salud", "/salud", "/estaticos")
# Canal en directo del panel: una conexión de minutos no es una petición lenta.
_SIN_DURACION = ("/f/vivo",)


def escribir(evento: str, nivel: str = "info", **campos) -> None:
    linea = {"ts": datetime.now(UTC).isoformat(timespec="milliseconds"), "nivel": nivel,
             "evento": evento}
    linea.update({k: v for k, v in campos.items() if v is not None})
    sys.stdout.write(json.dumps(linea, ensure_ascii=False, separators=(",", ":")) + "\n")
    sys.stdout.flush()


def anotar(request: Request, **campos) -> None:
    """Añade campos a la línea de la petición en curso."""
    request.scope.setdefault("state", {}).setdefault("registro", {}).update(campos)


def resumen_de_email(secreto: str, email: str) -> str:
    """Seudónimo estable de un email para los registros: permite ver que muchos fallos van contra
    la misma cuenta sin escribir de quién es. HMAC con una clave derivada del secreto del servidor:
    sin él no se puede comprobar si un email concreto es el de una línea."""
    clave = hashlib.sha256(b"registro-email:" + secreto.encode()).digest()
    return hmac.new(clave, email.strip().lower().encode(), hashlib.sha256).hexdigest()[:16]


class RegistroDePeticiones:
    """Middleware ASGI. Se añade el último (el más interno que aún ve la ruta ya resuelta)."""

    def __init__(self, app, servicio: str) -> None:
        self.app, self.servicio = app, servicio

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.app(scope, receive, send)
        inicio = time.perf_counter()
        recibido = dict(scope.get("headers") or []).get(b"x-request-id", b"").decode("latin-1")
        ident = recibido if _ID_VALIDO.match(recibido) else str(uuid.uuid4())
        scope.setdefault("state", {})["registro"] = {}
        estado = 500

        async def enviar(mensaje):
            nonlocal estado
            if mensaje["type"] == "http.response.start":
                estado = mensaje["status"]
            await send(mensaje)

        try:
            await self.app(scope, receive, enviar)
        finally:
            plantilla = getattr(scope.get("route"), "path", None) or "(sin ruta)"
            if not (estado < 400 and plantilla.startswith(_SIN_INTERES)):
                cliente = scope.get("client")
                escribir(
                    "peticion",
                    "error" if estado >= 500 else "aviso" if estado >= 400 else "info",
                    servicio=self.servicio,
                    id_peticion=ident,
                    metodo=scope.get("method"),
                    ruta=plantilla,
                    estado=estado,
                    ms=None if plantilla in _SIN_DURACION
                    else round((time.perf_counter() - inicio) * 1000, 1),
                    ip=cliente[0] if cliente else None,
                    **scope["state"].get("registro", {}),
                )
