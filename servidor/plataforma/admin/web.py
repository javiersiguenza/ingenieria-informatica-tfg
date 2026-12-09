# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Lo común a todas las páginas del panel: plantillas, sesión, formularios y CSRF."""

import hashlib
from collections.abc import Iterator
from contextvars import ContextVar
from datetime import UTC, datetime
from pathlib import Path
from typing import Annotated
from urllib.parse import parse_qs, urlencode
from zoneinfo import ZoneInfo

from fastapi import Depends, Request
from fastapi.responses import HTMLResponse, RedirectResponse
from jinja2 import Environment, FileSystemLoader, select_autoescape
from sqlalchemy.orm import Session

from plataforma.admin import acceso, graficos
from plataforma.admin.configuracion import AjustesAdmin
from plataforma.admin.seguridad import csrf_correcto, token_csrf

CARPETA = Path(__file__).parent
plantillas = Environment(
    loader=FileSystemLoader(CARPETA / "plantillas"),
    autoescape=select_autoescape(default=True),
    trim_blocks=True,
    lstrip_blocks=True,
)
MAX_FORMULARIO = 16 * 1024

MENSAJES = {
    "escenario_creado": "Escenario creado.",
    "escenario_renombrado": "Escenario renombrado.",
    "escenario_archivado": "Escenario archivado: la app ya no lo ofrece.",
    "escenario_restaurado": "Escenario restaurado.",
    "busqueda_excluida": "Búsqueda apartada del análisis.",
    "busqueda_incluida": "Búsqueda incluida de nuevo en el análisis.",
    "sesiones_cerradas": "Sesiones de la cuenta cerradas.",
    "cuenta_bloqueada": "Cuenta bloqueada y sesiones cerradas.",
    "cuenta_desbloqueada": "Cuenta desbloqueada.",
    "cuenta_borrada": "Cuenta borrada con todos sus datos.",
    "instalacion_borrada": "Instalación borrada con sus búsquedas y eventos.",
    "metricas_cerradas": "Recepción de métricas cerrada.",
    "metricas_abiertas": "Recepción de métricas abierta.",
    "configuracion_guardada": "Configuración de la app guardada.",
    "copia_pedida": "Copia pedida. Aparecerá en la lista en unos segundos: recarga la página.",
}
ERRORES = {
    "codigo": "Código de verificación incorrecto o ya usado. Espera al siguiente.",
    "motivo": "Indica el motivo (al menos 5 caracteres).",
    "confirmacion": "La confirmación no coincide con el identificador.",
    "nombre": "Nombre vacío, de más de 120 caracteres o ya existente.",
    "con_busquedas": "No se puede renombrar un escenario que ya tiene búsquedas.",
    "no_encontrada": "No hay ninguna cuenta con ese email.",
    "motivo_exclusion": "Elige un motivo de la lista.",
    "mensaje_largo": "El aviso de mantenimiento no puede pasar de 200 caracteres.",
    "version": "La versión debe ser del tipo 1.2 o 1.2.3.",
    "sin_peticiones": "Este servidor no admite pedir copias desde el panel.",
    "copia_pendiente": "Ya hay una copia pedida que aún no se ha hecho.",
    "copia_reciente": "Hay una copia de hace menos de cinco minutos.",
}


# Zona en que se muestran las horas. El contenedor está en UTC: sin esto el panel enseñaba las
# horas con una (o dos, en verano) de menos. La fija crear_app con AjustesAdmin.zona (un único
# panel por proceso).
zona_horaria: dict[str, ZoneInfo] = {"actual": ZoneInfo("Europe/Madrid")}


def _fecha(valor, formato: str = "%d/%m/%Y %H:%M") -> str:
    if valor is None:
        return "—"
    if isinstance(valor, datetime):
        if valor.tzinfo is None:
            valor = valor.replace(tzinfo=UTC)
        return valor.astimezone(zona_horaria["actual"]).strftime(formato)
    return valor.strftime(formato)


def _hace(valor) -> str:
    if valor is None:
        return "nunca"
    s = (datetime.now(UTC) - valor).total_seconds()
    if s < 60:
        return "hace un momento"
    for limite, divisor, unidad in ((3600, 60, "min"), (86400, 3600, "h"), (10**9, 86400, "d")):
        if s < limite:
            return f"hace {int(s // divisor)} {unidad}"
    return _fecha(valor)


def _bytes(n) -> str:
    if n is None:
        return "—"
    for unidad in ("B", "kB", "MB", "GB", "TB"):
        if n < 1024 or unidad == "TB":
            return f"{n:,.0f} {unidad}" if unidad == "B" else f"{n:,.1f} {unidad}"
        n /= 1024
    return str(n)


def _num(n, decimales: int = 0) -> str:
    if n is None:
        return "—"
    texto = f"{n:,.{decimales}f}"
    return texto.replace(",", " ").replace(".", ",")


plantillas.filters.update(fecha=_fecha, hace=_hace, bytes=_bytes, num=_num)
# Huella del contenido en la URL de cada fichero estático: tras un despliegue el navegador no usa
# la versión anterior que tenía en caché (se guardan una hora).
_HUELLAS = {
    f.name: hashlib.sha256(f.read_bytes()).hexdigest()[:10]
    for f in (CARPETA / "estaticos").iterdir()
    if f.is_file()
}


# Prefijo público de la petición en curso («/admin» detrás de Caddy). Lo fija el middleware que
# lo quita de la ruta al entrar; aquí se vuelve a poner en los enlaces y redirecciones.
prefijo_actual: ContextVar[str] = ContextVar("prefijo_actual", default="")


def url(ruta: str) -> str:
    return prefijo_actual.get() + ruta


def estatico(nombre: str) -> str:
    return url(f"/estaticos/{nombre}?v={_HUELLAS.get(nombre, '0')}")


plantillas.globals.update(graficos=graficos, estatico=estatico)


def ip_de(request: Request) -> str | None:
    return request.client.host if request.client else None


class NoAutenticado(Exception):
    """La petición no trae una sesión válida: se manda a /entrar (o 401 a un fragmento)."""


class CSRFIncorrecto(Exception):
    pass


def sesion_bd(request: Request) -> Iterator[Session]:
    with Session(request.app.state.motor) as sesion:
        yield sesion


BD = Annotated[Session, Depends(sesion_bd)]


def ajustes_de(request: Request) -> AjustesAdmin:
    return request.app.state.ajustes


Ajustes = Annotated[AjustesAdmin, Depends(ajustes_de)]


def admin_actual(request: Request, bd: BD, ajustes: Ajustes) -> acceso.AdminEnSesion:
    admin = acceso.sesion_actual(bd, ajustes, request.cookies.get(ajustes.nombre_cookie))
    if admin is None:
        raise NoAutenticado
    request.state.admin = admin
    return admin


Admin = Annotated[acceso.AdminEnSesion, Depends(admin_actual)]


def admin_sin_renovar(request: Request, bd: BD, ajustes: Ajustes) -> acceso.AdminEnSesion:
    admin = acceso.sesion_actual(bd, ajustes, request.cookies.get(ajustes.nombre_cookie),
                                 renovar=False)
    if admin is None:
        raise NoAutenticado
    return admin


AdminSinRenovar = Annotated[acceso.AdminEnSesion, Depends(admin_sin_renovar)]


async def formulario(request: Request) -> dict[str, str]:
    """Cuerpo application/x-www-form-urlencoded, con tope de tamaño. Un valor por campo."""
    cuerpo = await request.body()
    if len(cuerpo) > MAX_FORMULARIO:
        return {}
    datos = parse_qs(cuerpo.decode("utf-8", "replace"), keep_blank_values=True)
    return {k: v[0] for k, v in datos.items()}


async def formulario_seguro(request: Request, admin: Admin, ajustes: Ajustes) -> dict[str, str]:
    """Formulario de un administrador con sesión, con el token CSRF comprobado."""
    datos = await formulario(request)
    if not csrf_correcto(ajustes.clave_cifrado, admin.hash_sesion, datos.get("csrf", "")):
        raise CSRFIncorrecto
    return datos


Formulario = Annotated[dict[str, str], Depends(formulario_seguro)]


def pagina(request: Request, plantilla: str, **contexto) -> HTMLResponse:
    admin = getattr(request.state, "admin", None)
    ajustes: AjustesAdmin = request.app.state.ajustes
    contexto.setdefault("aviso", MENSAJES.get(request.query_params.get("aviso", "")))
    contexto.setdefault("error", ERRORES.get(request.query_params.get("error", "")))
    html = plantillas.get_template(plantilla).render(
        request=request,
        admin=admin,
        csrf=token_csrf(ajustes.clave_cifrado, admin.hash_sesion) if admin else "",
        ruta=request.url.path,
        P=prefijo_actual.get(),
        verificado=bool(admin and admin.verificada()),
        verificado_hasta=admin.verificada_hasta if admin else None,
        **contexto,
    )
    return HTMLResponse(html)


def volver(ruta: str, **parametros) -> RedirectResponse:
    """Redirección tras un POST (patrón POST/redirección/GET) con un aviso o un error."""
    destino = url(ruta) + ("?" + urlencode(parametros) if parametros else "")
    return RedirectResponse(destino, status_code=303)
