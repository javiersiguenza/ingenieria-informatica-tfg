# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Dependencias que comparten las rutas: base de datos, ajustes, límites y los dos tipos de
autenticación (token de acceso de una cuenta y token de dispositivo de una instalación).

Son dos credenciales distintas a propósito (AD-16): las rutas de la cuenta solo aceptan el token
de acceso y las de métricas solo el de dispositivo, así que una petición nunca lleva las dos
identidades y el servidor no puede relacionarlas.
"""

import uuid
from collections.abc import Iterator
from typing import Annotated

from fastapi import Depends, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy import select
from sqlalchemy.orm import Session

from plataforma import seguridad
from plataforma.configuracion import Ajustes
from plataforma.errores import ErrorAPI, no_autenticado
from plataforma.limitador import Limitador
from plataforma.modelos import Cuenta, Dispositivo

_portador = HTTPBearer(auto_error=False)
Portador = Annotated[HTTPAuthorizationCredentials | None, Depends(_portador)]


def _ajustes(request: Request) -> Ajustes:
    return request.app.state.ajustes


def _limitador(request: Request) -> Limitador:
    return request.app.state.limitador


def sesion_bd(request: Request) -> Iterator[Session]:
    with Session(request.app.state.motor) as sesion:
        yield sesion


BD = Annotated[Session, Depends(sesion_bd)]
Config = Annotated[Ajustes, Depends(_ajustes)]
Limite = Annotated[Limitador, Depends(_limitador)]


def acceso_actual(credenciales: Portador, ajustes: Config, bd: BD) -> seguridad.Acceso:
    """Exige un token de acceso válido de una cuenta que siga existiendo."""
    if credenciales is None:
        raise no_autenticado()
    try:
        acceso = seguridad.leer_token_acceso(credenciales.credentials, ajustes.jwt_secreto)
    except seguridad.TokenInvalido:
        raise no_autenticado("Token de acceso no válido o caducado") from None
    # Cuenta borrada o bloqueada con el token aún sin caducar.
    cuenta = bd.get(Cuenta, acceso.cuenta_id)
    if cuenta is None or cuenta.bloqueada_en is not None:
        raise no_autenticado("Token de acceso no válido o caducado")
    return acceso


AccesoActual = Annotated[seguridad.Acceso, Depends(acceso_actual)]


def dispositivo_actual(credenciales: Portador, bd: BD) -> uuid.UUID:
    """Exige el token de una instalación registrada y devuelve su identificador."""
    invalido = no_autenticado("Hace falta un token de dispositivo válido")
    # Tope de longitud: no se calcula el hash de un texto arbitrariamente largo.
    if credenciales is None or len(credenciales.credentials) > 200:
        raise invalido
    dispositivo_id = bd.scalar(
        select(Dispositivo.id).where(
            Dispositivo.hash_token == seguridad.hash_de_token(credenciales.credentials)
        )
    )
    if dispositivo_id is None:
        raise invalido
    return dispositivo_id


DispositivoActual = Annotated[uuid.UUID, Depends(dispositivo_actual)]


def exigir_hueco(espera_s: int) -> None:
    if espera_s:
        raise ErrorAPI(
            429,
            "demasiados_intentos",
            f"Demasiados intentos. Vuelve a probar en {espera_s} s",
            {"Retry-After": str(espera_s)},
        )


def limitar_por_ip(
    request: Request, limitador: Limitador, ruta: str, maximo: int, ventana_s: float
) -> None:
    # Detrás de Caddy, Uvicorn debe arrancar con --proxy-headers para ver la IP real (S05).
    ip = request.client.host if request.client else "desconocida"
    exigir_hueco(limitador.consumir(f"{ruta}:{ip}", maximo, ventana_s))
