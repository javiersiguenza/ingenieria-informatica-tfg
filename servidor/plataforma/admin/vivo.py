# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Canal en directo del panel (Server-Sent Events).

Una sola conexión HTTP por pestaña por la que el servidor envía, cada 2 s, las cifras de la
plataforma, el uso de procesador y memoria y lo que acaba de pasar (búsquedas recibidas, cuentas
e instalaciones nuevas, sesiones de la app y acciones del panel); y cada 10 s el estado de los
servicios. Se eligió SSE y no WebSocket porque solo hace falta enviar en un sentido, es HTTP
normal (pasa por Caddy y Cloudflare sin configurar nada) y el navegador reconecta solo.

El canal no renueva la sesión: comprueba en cada envío que sigue viva y, si caducó, avisa y se
cierra. La inactividad la decide el usuario (el script avisa de que hay actividad en /f/latido),
no el hecho de tener una pestaña abierta. La conexión dura como mucho 15 minutos; el navegador
vuelve a conectar y así se comprueba de nuevo la cookie.
"""

import json
from datetime import UTC, date, datetime, timedelta
from decimal import Decimal

import anyio
from fastapi import APIRouter, Request, Response
from fastapi.responses import StreamingResponse
from sqlalchemy.orm import Session

from plataforma.admin import acceso, consultas, sistema
from plataforma.admin.configuracion import AjustesAdmin
from plataforma.admin.web import Admin, AdminSinRenovar, Ajustes, prefijo_actual

vivo = APIRouter()

INTERVALO_S = 2.0
SERVICIOS_CADA = 5  # envíos: cada 10 s
DURACION_MAXIMA = 450  # envíos: 15 minutos


def _json(objeto) -> str:
    def convertir(valor):
        if isinstance(valor, datetime | date):
            return valor.isoformat()
        if isinstance(valor, Decimal):
            return float(valor)
        raise TypeError(type(valor).__name__)

    return json.dumps(objeto, default=convertir, separators=(",", ":"), ensure_ascii=False)


def evento(nombre: str, datos) -> str:
    return f"event: {nombre}\ndata: {_json(datos)}\n\n"


def pulso(bd: Session, cpu: float | None) -> dict:
    k = consultas.kpis(bd)
    p = consultas.progreso_evaluacion(bd)
    r = sistema.recursos()
    exito = k["exito_7d"]
    return {
        "hora": datetime.now(UTC),
        "cpu": None if cpu is None else round(cpu, 1),
        "carga": r.carga[0] if r.carga else None,
        "mem_pct": None if r.memoria_pct is None else round(r.memoria_pct, 1),
        "mem_usada": (r.memoria_total - r.memoria_libre) if r.memoria_total else None,
        "disco_pct": round(r.disco_pct, 1),
        "k": {
            "busquedas_hoy": k["busquedas_hoy"],
            "busquedas_7d": k["busquedas_7d"],
            "exito_7d": None if exito is None else round(float(exito) * 100, 1),
            "busquedas_total": k["busquedas_total"],
            "cuentas": k["cuentas"],
            "sesiones_abiertas": k["sesiones_abiertas"],
            "sesiones_en_uso": k["sesiones_en_uso"],
            "instalaciones": k["instalaciones"],
            "sospechosas": k["sospechosas"],
            "excluidas": k["excluidas"],
            "validas": p["validas"],
            "encontradas": p["encontradas"],
            "bd_bytes": k["bd_bytes"],
            "ultimo_lote": k["ultimo_lote"],
        },
    }


def _con_prefijo(items: list[dict], prefijo: str) -> list[dict]:
    return [dict(i, enlace=prefijo + i["enlace"]) if i["enlace"] else i for i in items]


@vivo.get("/f/vivo")
async def directo(request: Request, admin: AdminSinRenovar, ajustes: Ajustes,
                  n: int = DURACION_MAXIMA):
    motor = request.app.state.motor
    intervalo = getattr(request.app.state, "intervalo_vivo", INTERVALO_S)
    prefijo = prefijo_actual.get()
    envios = max(1, min(n, DURACION_MAXIMA))
    hash_sesion = admin.hash_sesion

    def leer(desde: datetime, cpu: float | None, con_servicios: bool):
        with Session(motor) as bd:
            if not acceso.sesion_viva(bd, ajustes, hash_sesion):
                return None
            datos = {"pulso": pulso(bd, cpu), "actividad": consultas.actividad(bd, desde, 30)}
        if con_servicios:
            datos["servicios"] = _servicios(motor, ajustes)
        return datos

    async def emitir():
        # Desde un poco antes de conectar: lo que pasó mientras se reconectaba no se pierde
        # (el navegador descarta las claves que ya tiene).
        desde = datetime.now(UTC) - timedelta(seconds=10)
        muestra = sistema.muestra_cpu()
        yield f"retry: 3000\n{evento('hola', {'intervalo': intervalo})}"
        for i in range(envios):
            if await request.is_disconnected():
                return
            await anyio.sleep(intervalo if i else min(intervalo, 0.5))
            nueva = sistema.muestra_cpu()
            cpu, muestra = sistema.uso_cpu(muestra, nueva), nueva
            datos = await anyio.to_thread.run_sync(leer, desde, cpu, i % SERVICIOS_CADA == 0)
            if datos is None:
                yield evento("fin", {"motivo": "sesion"})
                return
            yield evento("pulso", datos["pulso"])
            if datos["actividad"]:
                desde = max(a["momento"] for a in datos["actividad"])
                yield evento("actividad", _con_prefijo(datos["actividad"], prefijo))
            if "servicios" in datos:
                yield evento("servicios", datos["servicios"])
        yield evento("fin", {"motivo": "renovar"})

    return StreamingResponse(
        emitir(),
        media_type="text/event-stream",
        headers={
            # no-transform: que ningún intermediario lo comprima ni lo retenga.
            "Cache-Control": "no-store, no-transform",
            "X-Accel-Buffering": "no",
        },
    )


def _servicios(motor, ajustes: AjustesAdmin) -> list[dict]:
    lista, _ = sistema.servicios(motor, ajustes.url_api, ajustes.url_grafana, ajustes.caddy,
                                 ajustes.dominio)
    return [{"nombre": s.nombre, "estado": s.estado, "ms": s.ms} for s in lista]


@vivo.get("/f/latido", include_in_schema=False)
def latido(admin: Admin) -> Response:
    """El usuario está usando la página (ratón o teclado): la dependencia Admin ya renueva el
    plazo de inactividad. Sin contenido."""
    return Response(status_code=204)
