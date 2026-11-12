# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Primitivas de seguridad de la autenticación (AD-15, RNF-09): sin base de datos ni HTTP.

- Contraseñas: Argon2id con los parámetros del segundo perfil recomendado en RFC 9106
  (64 MiB, 3 pasadas, 4 hilos). Solo se guarda el hash, que incluye la sal y los parámetros.
- Token de acceso: JWT firmado con HS256, de vida corta. No se guarda en el servidor.
- Token de refresco: 256 bits aleatorios. El servidor solo guarda su SHA-256: como el token ya
  es aleatorio y largo, un hash rápido basta (no hay nada que adivinar por fuerza bruta).
"""

import hashlib
import secrets
import uuid
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta

import jwt
from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerificationError

ALGORITMO_JWT = "HS256"

_argon2 = PasswordHasher(time_cost=3, memory_cost=64 * 1024, parallelism=4)  # Argon2id
# Hash de una contraseña que nadie conoce: se verifica contra él cuando el email no existe, para
# que la respuesta tarde lo mismo que con un email que sí existe (no revelar qué cuentas hay).
_HASH_SENUELO = _argon2.hash(secrets.token_urlsafe(32))


class TokenInvalido(Exception):
    """El token de acceso no es válido: firma incorrecta, caducado o mal formado."""


@dataclass(frozen=True)
class Acceso:
    """Lo que afirma un token de acceso válido."""

    cuenta_id: uuid.UUID
    familia_id: uuid.UUID  # inicio de sesión del que procede: es lo que revoca el cierre de sesión


def ahora() -> datetime:
    return datetime.now(UTC)


# ------------------------------------------------------------------------------ contraseñas


def hash_de_contrasena(contrasena: str) -> str:
    return _argon2.hash(contrasena)


def contrasena_correcta(hash_guardado: str | None, contrasena: str) -> bool:
    """Compara con el hash guardado. Con None (la cuenta no existe) hace el mismo trabajo."""
    try:
        _argon2.verify(hash_guardado or _HASH_SENUELO, contrasena)
    except (VerificationError, InvalidHashError):
        return False
    return hash_guardado is not None


def hay_que_actualizar_hash(hash_guardado: str) -> bool:
    """Cierto si el hash se calculó con parámetros anteriores a los actuales."""
    return _argon2.check_needs_rehash(hash_guardado)


# ---------------------------------------------------------------------------- token de acceso


def crear_token_acceso(
    cuenta_id: uuid.UUID,
    familia_id: uuid.UUID,
    secreto: str,
    minutos: int,
    momento: datetime | None = None,
) -> str:
    emitido = momento or ahora()
    contenido = {
        "sub": str(cuenta_id),
        "fam": str(familia_id),
        "iat": emitido,
        "exp": emitido + timedelta(minutes=minutos),
    }
    return jwt.encode(contenido, secreto, algorithm=ALGORITMO_JWT)


def leer_token_acceso(token: str, secreto: str) -> Acceso:
    try:
        # La lista de algoritmos es cerrada: un token con «alg: none» u otro algoritmo se rechaza.
        contenido = jwt.decode(
            token,
            secreto,
            algorithms=[ALGORITMO_JWT],
            options={"require": ["exp", "iat", "sub", "fam"]},
        )
        return Acceso(uuid.UUID(contenido["sub"]), uuid.UUID(contenido["fam"]))
    except (jwt.PyJWTError, ValueError, TypeError) as error:
        raise TokenInvalido from error


# -------------------------------------------------------------------------- token de refresco


def nuevo_token_refresco() -> str:
    return secrets.token_urlsafe(32)


def hash_de_token(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()
