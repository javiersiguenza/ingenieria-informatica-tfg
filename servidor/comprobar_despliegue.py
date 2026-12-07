#!/usr/bin/env python3
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Comprueba desde fuera una plataforma en marcha (compose.yml): en el Mac o en el VPS.

Solo usa la biblioteca estándar, para poder ejecutarlo en cualquier máquina:
    python3 comprobar_despliegue.py https://plataforma.example.org
    python3 comprobar_despliegue.py https://plataforma.localhost:8443 --ip 127.0.0.1 \\
        --ca raiz.crt --http 8880 --sin-puertos   # en local, con la autoridad de Caddy (ver README)

No crea cuentas ni instalaciones: lo único que deja son líneas en el registro de accesos.
Con --limites agota además el límite de inicios de sesión de esta IP (se recupera en un minuto)
para comprobar que no se esquiva falseando X-Forwarded-For.
Sale con 1 si falla alguna comprobación.
"""

import argparse
import http.client
import json
import socket
import ssl
import sys
from urllib.parse import urlsplit

CABECERAS = {
    "strict-transport-security": "max-age=31536000",
    "x-content-type-options": "nosniff",
    "referrer-policy": "no-referrer",
}
# Puertos que la composición usa por dentro y no deben estar abiertos hacia fuera.
PUERTOS_INTERNOS = {
    5432: "PostgreSQL",
    8000: "API (Uvicorn)",
    3000: "Grafana",
    8090: "panel de administración (antes por túnel SSH)",
}


class Cliente:
    def __init__(self, base: str, ip: str | None, ca: str | None, sin_verificar: bool):
        partes = urlsplit(base)
        if partes.scheme != "https" or not partes.hostname:
            sys.exit("La dirección debe ser https://nombre[:puerto]")
        self.nombre, self.puerto = partes.hostname, partes.port or 443
        self.ip = ip or self.nombre
        self.tls = ssl.create_default_context(cafile=ca)
        if sin_verificar:
            self.tls.check_hostname = False
            self.tls.verify_mode = ssl.CERT_NONE

    def pedir(self, metodo, ruta, cuerpo=None, cabeceras=None, puerto_http=None):
        """Una petición sin seguir redirecciones. Devuelve (estado, cabeceras, cuerpo)."""
        if puerto_http:
            conexion = http.client.HTTPConnection(self.ip, puerto_http, timeout=15)
        else:
            # Se conecta a la IP indicada pero el certificado se valida contra el nombre.
            conexion = http.client.HTTPSConnection(
                self.nombre, self.puerto, timeout=15, context=self.tls
            )
            crudo = socket.create_connection((self.ip, self.puerto), timeout=15)
            conexion.sock = self.tls.wrap_socket(crudo, server_hostname=self.nombre)
        cabeceras = {"Host": self.nombre, **(cabeceras or {})}
        if isinstance(cuerpo, dict):
            cuerpo = json.dumps(cuerpo).encode()
            cabeceras["Content-Type"] = "application/json"
        try:
            try:
                conexion.request(metodo, ruta, body=cuerpo, headers=cabeceras)
            except (BrokenPipeError, ConnectionResetError, ssl.SSLEOFError):
                pass  # el servidor cortó un cuerpo demasiado grande: su respuesta ya está enviada
            try:
                r = conexion.getresponse()
            except (OSError, http.client.HTTPException) as error:
                return 0, {}, str(error).encode()  # sin respuesta: la comprobación fallará
            return r.status, {k.lower(): v for k, v in r.getheaders()}, r.read()
        finally:
            conexion.close()


def codigo(cuerpo: bytes) -> str | None:
    try:
        return json.loads(cuerpo).get("codigo")
    except (ValueError, AttributeError):
        return None


def comprobar(
    c: Cliente,
    puerto_http: int,
    limites: bool,
    puertos: bool = True,
    cloudflare: bool = False,
    origen: str | None = None,
) -> list[tuple[bool, str]]:
    hechas: list[tuple[bool, str]] = []

    def anotar(bien: bool, texto: str, detalle: object = "") -> None:
        hechas.append((bool(bien), texto if bien else f"{texto} → {detalle}"))

    estado, cab, cuerpo = c.pedir("GET", "/v1/salud")
    anotar(
        estado == 200 and json.loads(cuerpo) == {"estado": "ok"},
        "HTTPS con certificado válido; la API responde y llega a la base de datos",
        (estado, cuerpo[:80]),
    )
    for nombre, valor in CABECERAS.items():
        anotar(cab.get(nombre) == valor, f"Cabecera {nombre}", cab.get(nombre))
    anotar("no-store" in cab.get("cache-control", ""), "La API no se guarda en cachés", cab)
    if cloudflare:
        anotar(cab.get("server") == "cloudflare" and "cf-ray" in cab, "Pasa por Cloudflare", cab)
        anotar(cab.get("cf-cache-status", "DYNAMIC") in ("DYNAMIC", "BYPASS"), "Sin caché", cab)
    else:
        anotar(
            "server" not in cab and "via" not in cab, "No se anuncia el software del servidor", cab
        )

    estado, cab, _ = c.pedir("GET", "/v1/salud", puerto_http=puerto_http)
    anotar(
        estado in (301, 308) and cab.get("location", "").startswith(f"https://{c.nombre}"),
        f"El puerto {puerto_http} (HTTP) solo redirige a HTTPS",
        (estado, cab.get("location")),
    )

    for ruta in ("/", "/v2/salud", "/v1/docs", "/v1/openapi.json", "/metrics"):
        estado, cab, cuerpo = c.pedir("GET", ruta)
        anotar(estado == 404, f"GET {ruta} no existe (404)", estado)
    anotar(
        codigo(cuerpo) == "no_encontrado" and cab.get("x-content-type-options") == "nosniff",
        "Los errores de Caddy llevan el formato de la API y las cabeceras de seguridad",
        (cuerpo[:80], cab),
    )

    estado, _, cuerpo = c.pedir("GET", "/v1/cuentas/yo/preferencias")
    anotar(estado == 401 and codigo(cuerpo) == "no_autenticado", "Sin token, 401", estado)
    estado, _, cuerpo = c.pedir("GET", "/v1/escenarios")
    anotar(estado == 401, "Métricas sin token de dispositivo, 401", estado)
    estado, _, cuerpo = c.pedir("GET", "/v1/configuracion")
    try:
        claves = sorted(json.loads(cuerpo)) if estado == 200 else []
    except ValueError:
        claves = []
    anotar(
        claves == ["comprobacion_por_defecto", "mantenimiento", "version_minima"],
        "La configuración de la app se lee sin credenciales",
        (estado, cuerpo[:80]),
    )

    # Más de lo admitido (2 MB por defecto): lo corta Caddy, con y sin Content-Length.
    grande = b'{"email": "' + b"a" * 3_000_000 + b'"}'
    tipo = {"Content-Type": "application/json"}
    estado, _, cuerpo = c.pedir("POST", "/v1/sesiones/refresco", grande, tipo)
    anotar(
        estado == 413 and codigo(cuerpo) == "cuerpo_demasiado_grande",
        "Un cuerpo de 3 MB se rechaza con 413",
        (estado, cuerpo[:80]),
    )
    trozos = (grande[i : i + 65536] for i in range(0, len(grande), 65536))
    estado, _, _ = c.pedir("POST", "/v1/sesiones/refresco", trozos, tipo)
    anotar(estado == 413, "También si llega troceado, sin declarar su tamaño", estado)

    estado, cab, _ = c.pedir("GET", "/paneles/")
    anotar(
        estado == 302 and "/paneles/login" in cab.get("location", ""),
        "Los paneles piden iniciar sesión",
        (estado, cab.get("location")),
    )
    estado, cab, cuerpo = c.pedir("GET", "/paneles/login")
    anotar(estado == 200 and b"Grafana" in cuerpo, "Grafana responde bajo /paneles/", estado)
    anotar(cab.get("strict-transport-security"), "Los paneles llevan las cabeceras", cab)
    for ruta in ("/paneles/api/dashboards/uid/tfg-resultados", "/paneles/api/search"):
        estado, _, _ = c.pedir("GET", ruta)
        anotar(estado == 401, f"GET {ruta} sin sesión, 401", estado)
    for ruta in ("/paneles/api/health", "/paneles/metrics"):
        estado, _, _ = c.pedir("GET", ruta)
        anotar(estado == 404, f"GET {ruta} no se publica (404)", estado)

    estado, cab, _ = c.pedir("GET", "/admin/")
    anotar(
        estado == 303 and cab.get("location") == "/admin/entrar",
        "El panel de administración pide iniciar sesión",
        (estado, cab.get("location")),
    )
    estado, cab, cuerpo = c.pedir("GET", "/admin/entrar")
    anotar(estado == 200 and b"Rastro Admin" in cuerpo, "El panel responde bajo /admin/", estado)
    anotar(
        "default-src 'none'" in cab.get("content-security-policy", "")
        and cab.get("x-frame-options") == "DENY",
        "El panel lleva su política de seguridad de contenidos",
        cab,
    )
    # Con «no-referrer» los navegadores mandarían «Origin: null» y no se podría entrar.
    anotar(
        cab.get("referrer-policy") == "same-origin",
        "El panel lleva Referrer-Policy same-origin",
        cab.get("referrer-policy"),
    )
    formulario = {"Content-Type": "application/x-www-form-urlencoded"}
    estado, _, _ = c.pedir("POST", "/admin/entrar", b"usuario=x", formulario
                           | {"Origin": "https://otro.example"})
    anotar(estado == 403, "El panel rechaza formularios de otro origen", estado)
    estado, _, _ = c.pedir("GET", "/admin/cuentas")
    anotar(estado == 303, "Sin sesión, las páginas del panel no se ven", estado)
    estado, _, _ = c.pedir("GET", "/admin/f/vivo")
    anotar(estado == 303, "Sin sesión, el canal en directo del panel no se abre", estado)

    destino, cerrados = c.ip, PUERTOS_INTERNOS if puertos else {}
    if origen:  # con el proxy, el servidor no debe responder a quien entra sin pasar por él
        destino, cerrados = origen, {80: "HTTP directo", 443: "HTTPS directo"} | PUERTOS_INTERNOS
    for puerto, servicio in cerrados.items():
        try:
            socket.create_connection((destino, puerto), timeout=3).close()
            abierto = True
        except OSError:
            abierto = False
        anotar(not abierto, f"Puerto {puerto} ({servicio}) cerrado desde fuera", "abierto")

    if limites:
        # 10 intentos por minuto e IP. Si la API se fiase del X-Forwarded-For del cliente,
        # cada petición parecería venir de una IP distinta y nunca llegaría el 429.
        estados = []
        for i in range(12):
            estado, cab, _ = c.pedir(
                "POST",
                "/v1/sesiones",
                {"email": f"nadie{i}@example.com", "contrasena": "no es esta 123"},
                {"X-Forwarded-For": f"203.0.113.{i + 1}"}
                # Cloudflare rechaza que el cliente mande la suya; al origen directo sí se intenta.
                | ({} if cloudflare else {"CF-Connecting-IP": f"203.0.113.{i + 1}"}),
            )
            estados.append(estado)
        anotar(
            estados[0] == 401 and estados[-1] == 429 and "retry-after" in cab,
            "El límite por IP no se esquiva falseando cabeceras (429 al superarlo)",
            estados,
        )
    return hechas


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("base", help="https://nombre[:puerto]")
    p.add_argument("--ip", help="IP a la que conectar si el nombre aún no resuelve")
    p.add_argument("--ca", help="certificado raíz con el que validar (autoridad local de Caddy)")
    p.add_argument("--sin-verificar", action="store_true", help="no validar el certificado")
    p.add_argument("--http", type=int, default=80, help="puerto HTTP (80)")
    p.add_argument("--limites", action="store_true", help="agotar el límite de inicios de sesión")
    p.add_argument(
        "--sin-puertos",
        action="store_true",
        help="no mirar los puertos internos (en el Mac puede usarlos otro programa)",
    )
    p.add_argument(
        "--cloudflare",
        action="store_true",
        help="el nombre pasa por el proxy de Cloudflare (usar con --sin-puertos: los puertos "
        "internos se miran contra el origen, con --ip)",
    )
    p.add_argument("--origen", help="IP del servidor: comprobar que no admite acceso directo")
    a = p.parse_args()
    cliente = Cliente(a.base, a.ip, a.ca, a.sin_verificar)
    try:
        hechas = comprobar(cliente, a.http, a.limites, not a.sin_puertos, a.cloudflare, a.origen)
    except (OSError, ssl.SSLError) as error:
        print(f"✘ No se pudo conectar: {error}")
        return 1
    for bien, texto in hechas:
        print(("✔ " if bien else "✘ ") + texto)
    fallos = sum(not bien for bien, _ in hechas)
    print(f"\n{len(hechas) - fallos} de {len(hechas)} comprobaciones superadas")
    return 1 if fallos else 0


if __name__ == "__main__":
    sys.exit(main())
