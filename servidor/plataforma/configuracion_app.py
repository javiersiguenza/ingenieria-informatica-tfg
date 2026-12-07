# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Configuración remota de la app (A08): lo que el supervisor puede cambiar sin publicar otra
versión. La app la pide al arrancar, la guarda y sigue funcionando con la última recibida si no
hay red. Es pública (no lleva ningún dato de nadie) y no exige ninguna credencial, así que pedirla
no relaciona la instalación con la cuenta.
"""

from fastapi import APIRouter, Request
from pydantic import BaseModel
from sqlalchemy import select

from plataforma.dependencias import BD, Limite, limitar_por_ip
from plataforma.modelos import Configuracion

rutas = APIRouter(prefix="/v1", tags=["configuración"])

PETICIONES_POR_MINUTO = 60


class ConfiguracionDeLaApp(BaseModel):
    # Aviso que la app muestra y lee al abrirse (p. ej. una parada prevista del servidor).
    mantenimiento: str | None
    # Versión por debajo de la cual la app recomienda actualizarse («1.2» o «1.2.3»).
    version_minima: str | None
    # Valor inicial de la comprobación automática con el modelo de visión, mientras la persona
    # no lo haya cambiado en Ajustes.
    comprobacion_por_defecto: bool


def leer(bd) -> ConfiguracionDeLaApp:
    valores = dict(
        bd.execute(
            select(Configuracion.clave, Configuracion.valor).where(
                Configuracion.clave.like("app\\_%")
            )
        ).all()
    )
    return ConfiguracionDeLaApp(
        mantenimiento=valores.get("app_mantenimiento") or None,
        version_minima=valores.get("app_version_minima") or None,
        comprobacion_por_defecto=valores.get("app_comprobacion_vlm") is not False,
    )


@rutas.get("/configuracion", response_model=ConfiguracionDeLaApp)
def leer_configuracion(request: Request, bd: BD, limitador: Limite) -> ConfiguracionDeLaApp:
    limitar_por_ip(request, limitador, "configuracion", PETICIONES_POR_MINUTO, 60)
    return leer(bd)
