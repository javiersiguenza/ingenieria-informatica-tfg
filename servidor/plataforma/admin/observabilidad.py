# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Páginas del panel añadidas en la tercera fase: visor de registros (A05), seguridad y errores
(A06) y configuración remota de la app (A08)."""

import re
from urllib.parse import urlencode

from fastapi import APIRouter, Request
from fastapi.responses import HTMLResponse
from sqlalchemy import text

from plataforma import configuracion_app
from plataforma.admin import registros
from plataforma.admin.rutas import auditar_accion, confirmar
from plataforma.admin.web import BD, Admin, Ajustes, Formulario, pagina, volver

rutas = APIRouter()

_VERSION = re.compile(r"^\d{1,4}(\.\d{1,4}){0,2}$")
MENSAJE_MAXIMO = 200


# ------------------------------------------------------------------------------ registros


def _filtros(servicio: str, nivel: str, q: str, minutos: int) -> dict:
    return {
        "servicio": servicio if servicio in registros.SERVICIOS else "",
        "nivel": nivel if nivel in registros.NIVELES else "todos",
        "q": q.strip()[:120],
        "minutos": minutos if minutos in registros.INTERVALOS else 60,
    }


def _registros(ajustes, filtros: dict) -> dict:
    if not ajustes.url_loki:
        return {"lineas": [], "sin_loki": "El almacén de registros no está configurado."}
    try:
        return {"lineas": registros.lineas(ajustes.url_loki, filtros["servicio"],
                                           filtros["nivel"], filtros["q"], filtros["minutos"])}
    except registros.LokiNoDisponible:
        return {"lineas": [], "sin_loki": "El almacén de registros no responde."}


@rutas.get("/registros", response_class=HTMLResponse)
def ver_registros(request: Request, admin: Admin, ajustes: Ajustes, servicio: str = "",
                  nivel: str = "todos", q: str = "", minutos: int = 60, vivo: str = ""):
    filtros = _filtros(servicio, nivel, q, minutos)
    return pagina(
        request, "registros.html", **filtros, **_registros(ajustes, filtros),
        vivo=vivo == "1", consulta=urlencode(filtros),
        servicios=registros.SERVICIOS, niveles=registros.NIVELES,
        intervalos=registros.INTERVALOS,
        guardadas=[(nombre, urlencode(_filtros("", "todos", "", 60) | f))
                   for nombre, f in registros.GUARDADAS],
        limite=registros.LIMITE,
    )


@rutas.get("/f/registros", response_class=HTMLResponse)
def fragmento_registros(request: Request, admin: Admin, ajustes: Ajustes, servicio: str = "",
                        nivel: str = "todos", q: str = "", minutos: int = 60):
    filtros = _filtros(servicio, nivel, q, minutos)
    return pagina(request, "_registros.html", **filtros, **_registros(ajustes, filtros),
                  limite=registros.LIMITE)


# ------------------------------------------------------------------- seguridad y errores


@rutas.get("/seguridad", response_class=HTMLResponse)
def ver_seguridad(request: Request, admin: Admin, bd: BD, ajustes: Ajustes, minutos: int = 1440):
    minutos = minutos if minutos in (60, 1440, 10080) else 1440
    resumen, sin_loki = None, None
    if not ajustes.url_loki:
        sin_loki = "El almacén de registros no está configurado."
    else:
        try:
            resumen = registros.resumen_de_seguridad(ajustes.url_loki, minutos)
        except registros.LokiNoDisponible:
            sin_loki = "El almacén de registros no responde."
    # Los accesos al propio panel no salen de los registros sino de la auditoría, que no caduca
    # con ellos y no se puede alterar.
    desde = {"m": minutos}
    accesos = dict(bd.execute(text(
        "SELECT accion, count(*) FROM auditoria WHERE accion IN ('entrar', 'entrar_fallido') "
        "AND momento > now() - make_interval(mins => :m) GROUP BY accion"), desde).all())
    fallidos = bd.execute(text(
        "SELECT momento, administrador, resultado, ip FROM auditoria "
        "WHERE accion = 'entrar_fallido' AND momento > now() - make_interval(mins => :m) "
        "ORDER BY momento DESC LIMIT 15"), desde).mappings().all()
    return pagina(request, "seguridad.html", minutos=minutos, r=resumen, sin_loki=sin_loki,
                  accesos=accesos, fallidos=fallidos,
                  intervalos={60: "1 hora", 1440: "24 horas", 10080: "7 días"})


# ------------------------------------------------------------- configuración de la app


@rutas.get("/configuracion", response_class=HTMLResponse)
def ver_configuracion(request: Request, admin: Admin, bd: BD):
    cambio = bd.execute(text(
        "SELECT max(modificado) AS momento, max(modificado_por) AS quien FROM configuracion "
        "WHERE clave LIKE 'app\\_%' AND modificado_por IS NOT NULL")).mappings().one()
    return pagina(request, "configuracion.html", c=configuracion_app.leer(bd), cambio=cambio,
                  maximo=MENSAJE_MAXIMO)


@rutas.post("/configuracion")
def cambiar_configuracion(request: Request, admin: Admin, datos: Formulario, bd: BD,
                          ajustes: Ajustes):
    mensaje = " ".join(datos.get("mantenimiento", "").split())
    version = datos.get("version_minima", "").strip()
    if len(mensaje) > MENSAJE_MAXIMO:
        return volver("/configuracion", error="mensaje_largo")
    if version and not _VERSION.match(version):
        return volver("/configuracion", error="version")
    error = confirmar(bd, ajustes, admin, datos)
    if error:
        return volver("/configuracion", error=error)
    valores = {
        "app_mantenimiento": mensaje,
        "app_version_minima": version,
        "app_comprobacion_vlm": datos.get("comprobacion") == "1",
    }
    for clave, valor in valores.items():
        bd.execute(
            text("UPDATE configuracion SET valor = to_jsonb(CAST(:v AS " +
                 ("boolean" if isinstance(valor, bool) else "text") + ")), modificado = now(), "
                 "modificado_por = :a WHERE clave = :c"),
            {"v": valor, "a": admin.usuario, "c": clave},
        )
    auditar_accion(bd, request, admin, "configuracion_app", motivo=datos.get("motivo"))
    bd.commit()
    return volver("/configuracion", aviso="configuracion_guardada")
