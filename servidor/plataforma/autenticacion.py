# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Cuenta opcional: alta, inicio y cierre de sesión, refresco y borrado (RF-14, AD-15).

Rutas de arquitectura.md §8.2. Resumen del mecanismo:

- El inicio de sesión devuelve un token de acceso (JWT, 15 min) y uno de refresco (30 días).
- El de refresco es de un solo uso: al usarlo se revoca y se entrega otro de la misma «familia».
  Si llega uno ya usado, alguien más lo tiene (o lo tuvo): se revoca la familia entera y hay que
  volver a iniciar sesión.
- Cerrar sesión revoca la familia; borrar la cuenta lo borra todo en cascada. El token de acceso
  no se puede revocar: deja de servir al caducar (15 min como mucho) o al borrar la cuenta.
"""

import re
import uuid
from collections.abc import Iterator
from datetime import timedelta
from typing import Annotated

from fastapi import APIRouter, Depends, Request, Response
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator
from sqlalchemy import delete, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from plataforma import seguridad
from plataforma.configuracion import Ajustes
from plataforma.errores import ErrorAPI, no_autenticado
from plataforma.limitador import Limitador
from plataforma.modelos import Cuenta, TokenRefresco

# Sin reglas de composición (mayúsculas, símbolos…): lo que cuenta es la longitud (OWASP ASVS).
# El máximo evita que calcular el hash de un texto enorme sirva para saturar el servidor.
CONTRASENA_MIN = 8
CONTRASENA_MAX = 128
_EMAIL = re.compile(r"^[^@\s]+@[^@\s.]+(\.[^@\s.]+)+$")
_VENTANA_FALLOS_S = 15 * 60

rutas = APIRouter(prefix="/v1", tags=["cuenta"])
_portador = HTTPBearer(auto_error=False)


# ------------------------------------------------------------------------------ esquemas


class _Entrada(BaseModel):
    model_config = ConfigDict(extra="forbid")


class _ConEmail(_Entrada):
    email: str = Field(max_length=254)

    @field_validator("email")
    @classmethod
    def _normalizar(cls, valor: str) -> str:
        # Mismo criterio que el CHECK de la tabla: minúsculas y forma básica. No se comprueba
        # que el buzón exista: la plataforma no envía correo.
        email = valor.strip().lower()
        if not email.isascii() or not _EMAIL.fullmatch(email):
            raise ValueError("email no válido")
        return email


class Alta(_ConEmail):
    contrasena: str = Field(min_length=CONTRASENA_MIN, max_length=CONTRASENA_MAX)

    @model_validator(mode="after")
    def _distinta_del_email(self) -> "Alta":
        if self.contrasena.strip().lower() == self.email:
            raise ValueError("la contraseña no puede ser el email")
        return self


class Credenciales(_ConEmail):
    # Sin longitud mínima: al iniciar sesión solo se compara, no se aplica la política de alta.
    contrasena: str = Field(min_length=1, max_length=CONTRASENA_MAX)


class Refresco(_Entrada):
    token_refresco: str = Field(min_length=1, max_length=200)


class Tokens(BaseModel):
    token_acceso: str
    tipo: str = "Bearer"
    caduca_en: int  # segundos de validez del token de acceso
    token_refresco: str


# ---------------------------------------------------------------------------- dependencias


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


def acceso_actual(
    credenciales: Annotated[HTTPAuthorizationCredentials | None, Depends(_portador)],
    ajustes: Config,
    bd: BD,
) -> seguridad.Acceso:
    """Exige un token de acceso válido de una cuenta que siga existiendo."""
    if credenciales is None:
        raise no_autenticado()
    try:
        acceso = seguridad.leer_token_acceso(credenciales.credentials, ajustes.jwt_secreto)
    except seguridad.TokenInvalido:
        raise no_autenticado("Token de acceso no válido o caducado") from None
    if bd.get(Cuenta, acceso.cuenta_id) is None:  # cuenta borrada con el token aún sin caducar
        raise no_autenticado("Token de acceso no válido o caducado")
    return acceso


AccesoActual = Annotated[seguridad.Acceso, Depends(acceso_actual)]


# ------------------------------------------------------------------------------ ayudas


def _limitar_por_ip(
    request: Request, limitador: Limitador, ruta: str, maximo: int, ventana_s: float
) -> None:
    # Detrás de Caddy, Uvicorn debe arrancar con --proxy-headers para ver la IP real (S05).
    ip = request.client.host if request.client else "desconocida"
    _exigir_hueco(limitador.consumir(f"{ruta}:{ip}", maximo, ventana_s))


def _exigir_hueco(espera_s: int) -> None:
    if espera_s:
        raise ErrorAPI(
            429,
            "demasiados_intentos",
            f"Demasiados intentos. Vuelve a probar en {espera_s} s",
            {"Retry-After": str(espera_s)},
        )


def _emitir_tokens(
    bd: Session, ajustes: Ajustes, cuenta_id: uuid.UUID, familia_id: uuid.UUID
) -> Tokens:
    """Añade a la sesión un token de refresco nuevo de esa familia (no hace commit)."""
    refresco = seguridad.nuevo_token_refresco()
    bd.add(
        TokenRefresco(
            cuenta_id=cuenta_id,
            familia_id=familia_id,
            hash_token=seguridad.hash_de_token(refresco),
            caduca=seguridad.ahora() + timedelta(days=ajustes.dias_refresco),
        )
    )
    return Tokens(
        token_acceso=seguridad.crear_token_acceso(
            cuenta_id, familia_id, ajustes.jwt_secreto, ajustes.minutos_acceso
        ),
        caduca_en=ajustes.minutos_acceso * 60,
        token_refresco=refresco,
    )


def _revocar_familia(bd: Session, familia_id: uuid.UUID) -> None:
    bd.execute(
        update(TokenRefresco)
        .where(TokenRefresco.familia_id == familia_id, TokenRefresco.revocado.is_(None))
        .values(revocado=seguridad.ahora())
    )


# -------------------------------------------------------------------------------- rutas


@rutas.post("/cuentas", status_code=201, response_model=Tokens)
def crear_cuenta(
    datos: Alta, request: Request, respuesta: Response, bd: BD, ajustes: Config, limitador: Limite
) -> Tokens:
    """Alta con email y contraseña. Deja la sesión iniciada."""
    _limitar_por_ip(request, limitador, "alta", ajustes.altas_por_hora, 3600)
    cuenta = Cuenta(
        email=datos.email, hash_contrasena=seguridad.hash_de_contrasena(datos.contrasena)
    )
    bd.add(cuenta)
    try:
        bd.flush()
    except IntegrityError:
        # Responder distinto revela que el email tiene cuenta. Evitarlo exigiría confirmar el
        # alta por correo, que la plataforma no envía; lo frena el límite de altas por IP.
        raise ErrorAPI(409, "email_en_uso", "Ya existe una cuenta con ese email") from None
    tokens = _emitir_tokens(bd, ajustes, cuenta.id, uuid.uuid4())
    bd.commit()
    respuesta.headers["Cache-Control"] = "no-store"
    return tokens


@rutas.post("/sesiones", response_model=Tokens)
def iniciar_sesion(
    datos: Credenciales,
    request: Request,
    respuesta: Response,
    bd: BD,
    ajustes: Config,
    limitador: Limite,
) -> Tokens:
    _limitar_por_ip(request, limitador, "sesion", ajustes.intentos_por_minuto, 60)
    clave_fallos = f"fallos:{datos.email}"
    _exigir_hueco(limitador.espera(clave_fallos, ajustes.fallos_por_email, _VENTANA_FALLOS_S))

    cuenta = bd.scalar(select(Cuenta).where(Cuenta.email == datos.email))
    hash_guardado = cuenta.hash_contrasena if cuenta else None
    if not seguridad.contrasena_correcta(hash_guardado, datos.contrasena):
        limitador.anotar(clave_fallos, _VENTANA_FALLOS_S)
        # Mismo error si el email no existe o si la contraseña es incorrecta.
        raise ErrorAPI(401, "credenciales_invalidas", "Email o contraseña incorrectos")
    limitador.olvidar(clave_fallos)

    if seguridad.hay_que_actualizar_hash(cuenta.hash_contrasena):
        cuenta.hash_contrasena = seguridad.hash_de_contrasena(datos.contrasena)
    tokens = _emitir_tokens(bd, ajustes, cuenta.id, uuid.uuid4())
    bd.commit()
    respuesta.headers["Cache-Control"] = "no-store"
    return tokens


@rutas.post("/sesiones/refresco", response_model=Tokens)
def refrescar_sesion(
    datos: Refresco,
    request: Request,
    respuesta: Response,
    bd: BD,
    ajustes: Config,
    limitador: Limite,
) -> Tokens:
    """Cambia un token de refresco vigente por un par de tokens nuevo (rotación)."""
    _limitar_por_ip(request, limitador, "refresco", ajustes.intentos_por_minuto, 60)
    invalido = ErrorAPI(401, "refresco_invalido", "Hay que volver a iniciar sesión")
    momento = seguridad.ahora()
    # FOR UPDATE: dos peticiones simultáneas con el mismo token no pueden rotarlo las dos.
    token = bd.scalar(
        select(TokenRefresco)
        .where(TokenRefresco.hash_token == seguridad.hash_de_token(datos.token_refresco))
        .with_for_update()
    )
    if token is None:
        raise invalido
    if token.revocado is not None:
        # Token ya usado o de una sesión cerrada: posible robo. Se cierra la sesión entera.
        _revocar_familia(bd, token.familia_id)
        bd.commit()
        raise invalido
    if token.caduca <= momento:
        raise invalido

    token.revocado = momento
    # De paso se limpian los tokens caducados de la cuenta: ya no sirven para nada.
    bd.execute(
        delete(TokenRefresco).where(
            TokenRefresco.cuenta_id == token.cuenta_id, TokenRefresco.caduca <= momento
        )
    )
    tokens = _emitir_tokens(bd, ajustes, token.cuenta_id, token.familia_id)
    bd.commit()
    respuesta.headers["Cache-Control"] = "no-store"
    return tokens


@rutas.delete("/sesiones/actual", status_code=204)
def cerrar_sesion(acceso: AccesoActual, bd: BD) -> None:
    """Cierra la sesión desde la que se llama: su token de refresco deja de servir."""
    _revocar_familia(bd, acceso.familia_id)
    bd.commit()


@rutas.delete("/cuentas/yo", status_code=204)
def borrar_cuenta(acceso: AccesoActual, bd: BD) -> None:
    """Derecho de supresión (RNF-10): borra la cuenta y, en cascada, todo lo asociado."""
    bd.execute(delete(Cuenta).where(Cuenta.id == acceso.cuenta_id))
    bd.commit()
