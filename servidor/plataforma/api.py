# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Aplicación FastAPI de la plataforma. Arranque: uvicorn plataforma.api:crear_app --factory"""

from fastapi import FastAPI, Request
from sqlalchemy import Engine, create_engine, text

from plataforma import autenticacion, configuracion_app, metricas, sincronizacion
from plataforma.configuracion import Ajustes
from plataforma.errores import ErrorAPI, registrar_manejadores
from plataforma.limitador import Limitador
from plataforma.registro import RegistroDePeticiones


def crear_app(ajustes: Ajustes | None = None, motor: Engine | None = None) -> FastAPI:
    ajustes = ajustes or Ajustes.del_entorno()
    app = FastAPI(
        title="Plataforma de experimentación del TFG",
        version="0.1.0",
        docs_url="/v1/docs" if ajustes.documentacion else None,
        openapi_url="/v1/openapi.json" if ajustes.documentacion else None,
        redoc_url=None,
    )
    app.state.ajustes = ajustes
    app.state.motor = motor or create_engine(ajustes.bd_url, pool_pre_ping=True)
    app.state.limitador = Limitador()
    registrar_manejadores(app)
    app.add_middleware(RegistroDePeticiones, servicio="api")
    app.include_router(autenticacion.rutas)
    app.include_router(sincronizacion.rutas)
    app.include_router(metricas.rutas)
    app.include_router(configuracion_app.rutas)

    @app.get("/v1/salud", tags=["servicio"])
    def salud(request: Request) -> dict[str, str]:
        """Para el despliegue (RNF-08): responde si la API llega a la base de datos."""
        try:
            with request.app.state.motor.connect() as conexion:
                conexion.execute(text("SELECT 1"))
        except Exception:
            raise ErrorAPI(503, "sin_base_de_datos", "La base de datos no responde") from None
        return {"estado": "ok"}

    return app
