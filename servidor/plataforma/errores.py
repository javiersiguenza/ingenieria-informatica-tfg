# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Errores de la API con un formato único: {"codigo": ..., "mensaje": ...}.

La app decide qué decir en voz alta a partir de «codigo»; «mensaje» es una ayuda para depurar.
"""

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as HTTPExceptionStarlette

from plataforma.registro import anotar


class ErrorAPI(Exception):
    def __init__(
        self, estado: int, codigo: str, mensaje: str, cabeceras: dict[str, str] | None = None
    ) -> None:
        super().__init__(mensaje)
        self.estado = estado
        self.codigo = codigo
        self.mensaje = mensaje
        self.cabeceras = cabeceras


def no_autenticado(mensaje: str = "Hace falta un token de acceso válido") -> ErrorAPI:
    return ErrorAPI(401, "no_autenticado", mensaje, {"WWW-Authenticate": "Bearer"})


def registrar_manejadores(app: FastAPI) -> None:
    @app.exception_handler(ErrorAPI)
    def _error_api(request: Request, error: ErrorAPI) -> JSONResponse:
        anotar(request, codigo=error.codigo)
        return JSONResponse(
            {"codigo": error.codigo, "mensaje": error.mensaje},
            status_code=error.estado,
            headers=error.cabeceras,
        )

    @app.exception_handler(RequestValidationError)
    def _datos_invalidos(request: Request, error: RequestValidationError) -> JSONResponse:
        anotar(request, codigo="datos_invalidos")
        # La respuesta de FastAPI por defecto devuelve el valor recibido («input»), que aquí
        # puede ser una contraseña: solo se indica qué campo falla y por qué tipo de motivo.
        campos = [
            {"campo": ".".join(str(p) for p in e["loc"] if p != "body"), "motivo": e["type"]}
            for e in error.errors()
        ]
        return JSONResponse(
            {"codigo": "datos_invalidos", "mensaje": "Datos no válidos", "campos": campos},
            status_code=422,
        )

    @app.exception_handler(HTTPExceptionStarlette)
    def _error_http(_: Request, error: HTTPExceptionStarlette) -> JSONResponse:
        # Rutas inexistentes, métodos no admitidos… con el mismo formato que el resto.
        return JSONResponse(
            {"codigo": f"http_{error.status_code}", "mensaje": str(error.detail)},
            status_code=error.status_code,
            headers=error.headers,
        )
