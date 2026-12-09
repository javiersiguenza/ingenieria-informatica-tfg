# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Aplicación del panel de administración. Arranque:
    uvicorn plataforma.admin.app:crear_app --factory

Escucha solo en la red interna; en el VPS Caddy lo publica en https://<dominio>/admin/ (detrás de
Cloudflare, como Grafana). Todas las respuestas llevan cabeceras de seguridad estrictas.
"""

from datetime import UTC, datetime, timedelta
from zoneinfo import ZoneInfo

from fastapi import FastAPI, Request
from fastapi.responses import HTMLResponse, PlainTextResponse, RedirectResponse, Response
from fastapi.staticfiles import StaticFiles
from sqlalchemy import Engine, create_engine, text
from starlette.middleware.trustedhost import TrustedHostMiddleware

from plataforma.admin import (
    acceso,
    consultas,
    observabilidad,
    operaciones,
    rutas,
    seguridad,
    sistema,
    vivo,
    web,
)
from plataforma.admin.configuracion import AjustesAdmin
from plataforma.admin.web import (
    BD,
    CARPETA,
    Admin,
    Ajustes,
    CSRFIncorrecto,
    Formulario,
    NoAutenticado,
    formulario,
    ip_de,
    pagina,
    prefijo_actual,
    url,
    volver,
)
from plataforma.limitador import Limitador
from plataforma.registro import RegistroDePeticiones

CABECERAS = {
    "Content-Security-Policy": (
        "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; "
        "connect-src 'self'; font-src 'self'; form-action 'self'; frame-ancestors 'none'; "
        "base-uri 'none'"
    ),
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    # same-origin y no no-referrer: con no-referrer los navegadores mandan «Origin: null» en los
    # formularios y la comprobación de origen los rechazaría todos (visto al probarlo en Chrome).
    # Hacia otros sitios sigue sin enviarse nada.
    "Referrer-Policy": "same-origin",
    "Cross-Origin-Opener-Policy": "same-origin",
    "Cross-Origin-Resource-Policy": "same-origin",
    "Permissions-Policy": "camera=(), microphone=(), geolocation=(), payment=()",
    "Cache-Control": "no-store",
}


class QuitarPrefijo:
    """Middleware ASGI: «/admin/cuentas» → «/cuentas» y recuerda el prefijo para generar enlaces.
    Una ruta sin el prefijo también se atiende (comprobación de salud del contenedor)."""

    def __init__(self, app, prefijo: str):
        self.app, self.prefijo = app, prefijo

    async def __call__(self, scope, receive, send):
        if scope["type"] == "http" and self.prefijo:
            ruta: str = scope["path"]
            if ruta == self.prefijo or ruta.startswith(self.prefijo + "/"):
                resto = ruta[len(self.prefijo):] or "/"
                scope = dict(scope, path=resto, raw_path=resto.encode())
                token = prefijo_actual.set(self.prefijo)
                try:
                    return await self.app(scope, receive, send)
                finally:
                    prefijo_actual.reset(token)
        return await self.app(scope, receive, send)


ETIQUETAS_ACTIVIDAD = {"busqueda": "Búsqueda", "cuenta": "Cuenta", "instalacion": "Instalación",
                       "sesion": "Sesión", "panel": "Panel"}


def crear_app(ajustes: AjustesAdmin | None = None, motor: Engine | None = None) -> FastAPI:
    ajustes = ajustes or AjustesAdmin.del_entorno()
    app = FastAPI(title="Rastro Admin", docs_url=None, redoc_url=None, openapi_url=None)
    app.state.ajustes = ajustes
    # Las consultas cuentan los días («hoy», búsquedas por día) en la zona del panel, no en UTC.
    app.state.motor = motor or create_engine(
        ajustes.bd_url, pool_pre_ping=True, pool_size=3,
        connect_args={"options": f"-c timezone={ajustes.zona}"},
    )
    web.zona_horaria["actual"] = ZoneInfo(ajustes.zona)
    app.state.limitador = Limitador()
    app.add_middleware(TrustedHostMiddleware, allowed_hosts=list(ajustes.hosts))

    @app.middleware("http")
    async def cabeceras_y_origen(request: Request, siguiente):
        # Defensa adicional contra CSRF: una petición que cambia algo y viene de otro origen se
        # rechaza aunque trajera el token (SameSite=Strict ya impide que lleve la cookie).
        if request.method not in ("GET", "HEAD"):
            origen = request.headers.get("origin")
            if origen and (origen == "null" or origen.split("://", 1)[-1] !=
                           request.headers.get("host")):
                return PlainTextResponse("Origen no permitido", status_code=403)
        respuesta = await siguiente(request)
        for clave, valor in CABECERAS.items():
            respuesta.headers.setdefault(clave, valor)
        if request.url.path.startswith("/estaticos/"):
            respuesta.headers["Cache-Control"] = "private, max-age=3600"
        return respuesta

    @app.exception_handler(NoAutenticado)
    async def sin_sesion(request: Request, _: NoAutenticado):
        if request.headers.get("x-fragmento") == "1":
            return PlainTextResponse("Sesión caducada", status_code=401)
        return RedirectResponse(url("/entrar"), status_code=303)

    @app.exception_handler(CSRFIncorrecto)
    async def sin_csrf(_: Request, __: CSRFIncorrecto):
        return PlainTextResponse(
            "El formulario ha caducado. Vuelve atrás y recarga la página.", status_code=403
        )

    app.add_middleware(RegistroDePeticiones, servicio="admin")
    # El último añadido es el más externo: el prefijo se quita antes que nada.
    app.add_middleware(QuitarPrefijo, prefijo=ajustes.prefijo)
    app.mount("/estaticos", StaticFiles(directory=CARPETA / "estaticos"), name="estaticos")
    app.include_router(rutas.rutas)
    app.include_router(vivo.vivo)
    app.include_router(observabilidad.rutas)
    app.include_router(operaciones.rutas)

    # ------------------------------------------------------------------------- acceso

    @app.get("/entrar", response_class=HTMLResponse)
    def ver_entrar(request: Request, bd: BD, ajustes: Ajustes):
        if acceso.sesion_actual(bd, ajustes, request.cookies.get(ajustes.nombre_cookie)):
            return RedirectResponse(url("/"), status_code=303)
        return pagina(request, "entrar.html")

    def _limite(request: Request, ajustes: AjustesAdmin, plantilla: str, **contexto):
        espera = request.app.state.limitador.consumir(
            f"entrar:{ip_de(request)}", ajustes.intentos_por_minuto, 60
        )
        if not espera:
            return None
        respuesta = pagina(request, "entrar.html", error=f"Demasiados intentos. Espera {espera} s.",
                           **contexto)
        respuesta.status_code = 429
        return respuesta

    def _con_sesion(ajustes: AjustesAdmin, identificador: str) -> RedirectResponse:
        respuesta = RedirectResponse(url("/"), status_code=303)
        respuesta.set_cookie(
            ajustes.nombre_cookie,
            identificador,
            max_age=int(timedelta(hours=ajustes.horas_maximas).total_seconds()),
            path="/",
            secure=ajustes.cookie_segura,
            httponly=True,
            samesite="strict",
        )
        respuesta.delete_cookie(ajustes.nombre_cookie_paso, path="/", secure=ajustes.cookie_segura,
                                httponly=True, samesite="strict")
        return respuesta

    @app.post("/entrar")
    async def hacer_entrar(request: Request, bd: BD, ajustes: Ajustes):
        """Primer paso (usuario y contraseña). Si llega también el código, los dos a la vez."""
        datos = await formulario(request)
        usuario = datos.get("usuario", "")[:32]
        if limitado := _limite(request, ajustes, "entrar.html", usuario=usuario):
            return limitado
        try:
            if "codigo" in datos:
                return _con_sesion(ajustes, acceso.entrar(
                    bd, ajustes, usuario, datos.get("contrasena", ""), datos["codigo"],
                    ip_de(request),
                ))
            admin = acceso.comprobar_contrasena(
                bd, ajustes, usuario, datos.get("contrasena", ""), ip_de(request)
            )
            admin_id = admin.id
            bd.commit()
        except acceso.AccesoDenegado as error:
            respuesta = pagina(request, "entrar.html", error=error.mensaje, usuario=usuario)
            respuesta.status_code = 401
            return respuesta
        respuesta = RedirectResponse(url("/entrar/codigo"), status_code=303)
        respuesta.set_cookie(
            ajustes.nombre_cookie_paso,
            seguridad.token_paso(ajustes.clave_cifrado, admin_id),
            max_age=seguridad.PASO_INTERMEDIO_S,
            path="/",
            secure=ajustes.cookie_segura,
            httponly=True,
            samesite="strict",
        )
        return respuesta

    def _admin_del_paso(request: Request, ajustes: AjustesAdmin) -> int | None:
        return seguridad.leer_token_paso(ajustes.clave_cifrado,
                                         request.cookies.get(ajustes.nombre_cookie_paso))

    @app.get("/entrar/codigo", response_class=HTMLResponse)
    def ver_codigo(request: Request, ajustes: Ajustes):
        if _admin_del_paso(request, ajustes) is None:
            return RedirectResponse(url("/entrar"), status_code=303)
        return pagina(request, "entrar.html", paso="codigo")

    @app.post("/entrar/codigo")
    async def hacer_codigo(request: Request, bd: BD, ajustes: Ajustes):
        """Segundo paso: el código, en una página aparte (Safari lo propone ahí)."""
        datos = await formulario(request)
        admin_id = _admin_del_paso(request, ajustes)
        if admin_id is None:
            return RedirectResponse(url("/entrar"), status_code=303)
        if limitado := _limite(request, ajustes, "entrar.html", paso="codigo"):
            return limitado
        try:
            admin = acceso.admin_del_paso(bd, ajustes, admin_id, ip_de(request))
            identificador = acceso.completar_entrada(bd, ajustes, admin, datos.get("codigo", ""),
                                                     ip_de(request))
        except acceso.AccesoDenegado as error:
            mensaje = ("Código incorrecto o ya usado. Espera al siguiente."
                       if error.mensaje == acceso.AccesoDenegado().mensaje else error.mensaje)
            respuesta = pagina(request, "entrar.html", error=mensaje, paso="codigo")
            respuesta.status_code = 401
            return respuesta
        return _con_sesion(ajustes, identificador)

    @app.post("/salir")
    def hacer_salir(request: Request, admin: Admin, _: Formulario, bd: BD, ajustes: Ajustes):
        acceso.salir(bd, admin, ip_de(request))
        respuesta = RedirectResponse(url("/entrar"), status_code=303)
        respuesta.delete_cookie(ajustes.nombre_cookie, path="/", secure=ajustes.cookie_segura,
                                httponly=True, samesite="strict")
        return respuesta

    # ------------------------------------------------------------------------- inicio

    def _estado(request: Request, bd, ajustes: AjustesAdmin) -> dict:
        servicios, caducidad = sistema.servicios(
            request.app.state.motor, ajustes.url_api, ajustes.url_grafana, ajustes.caddy,
            ajustes.dominio,
        )
        recursos = sistema.recursos()
        copias = sistema.copias(ajustes.dir_copias)
        kpis = consultas.kpis(bd)
        cerrada = consultas.recepcion_cerrada(bd)
        return {
            "servicios": servicios,
            "caducidad": caducidad,
            "recursos": recursos,
            "copias": copias,
            "kpis": kpis,
            "cerrada": cerrada,
            "alertas": rutas.alertas(servicios, caducidad, recursos, copias, kpis, cerrada,
                                     ajustes.dir_copias != "") + operaciones.alertas(ajustes),
            "arranque": datetime.fromtimestamp(sistema.ARRANQUE, UTC),
        }

    @app.get("/", response_class=HTMLResponse)
    def inicio(request: Request, admin: Admin, bd: BD, ajustes: Ajustes):
        return pagina(
            request,
            "inicio.html",
            **_estado(request, bd, ajustes),
            dias=consultas.busquedas_por_dia(bd, 14),
            acciones=consultas.ultimas_acciones(bd),
            progreso=consultas.progreso_evaluacion(bd),
            objetivo=ajustes.objetivo_busquedas,
            actividad=list(reversed(consultas.actividad(
                bd, datetime.now(UTC) - timedelta(hours=24), 12))),
            etiquetas=ETIQUETAS_ACTIVIDAD,
        )

    @app.get("/f/estado", response_class=HTMLResponse)
    def fragmento_estado(request: Request, admin: Admin, bd: BD, ajustes: Ajustes):
        return pagina(request, "_estado.html", **_estado(request, bd, ajustes))

    @app.post("/recepcion")
    def cambiar_recepcion(request: Request, admin: Admin, datos: Formulario, bd: BD,
                          ajustes: Ajustes):
        cerrar = datos.get("cerrar") == "1"
        destino = "/operaciones" if datos.get("volver") == "operaciones" else "/"
        error = rutas.confirmar(bd, ajustes, admin, datos)
        if error:
            return volver(destino, error=error)
        bd.execute(
            text("UPDATE configuracion SET valor = CAST(:v AS jsonb), modificado = now(), "
                 "modificado_por = :a WHERE clave = 'metricas_cerradas'"),
            {"v": "true" if cerrar else "false", "a": admin.usuario},
        )
        rutas.auditar_accion(bd, request, admin, "metricas_cerrar" if cerrar else
                             "metricas_abrir", motivo=datos.get("motivo"))
        bd.commit()
        return volver(destino, aviso="metricas_cerradas" if cerrar else "metricas_abiertas")

    @app.get("/buscar", response_class=HTMLResponse)
    def buscar(request: Request, admin: Admin, bd: BD, q: str = ""):
        resultados = consultas.buscar(bd, q)
        if len(resultados) == 1:
            return RedirectResponse(url(resultados[0][2]), status_code=303)
        return pagina(request, "buscar.html", q=q[:60], resultados=resultados)

    @app.get("/salud", include_in_schema=False)
    def salud(request: Request) -> Response:
        """Para el healthcheck del contenedor: sin sesión y sin datos."""
        with request.app.state.motor.connect() as conexion:
            conexion.execute(text("SELECT 1"))
        return PlainTextResponse("ok")

    return app
