# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Primitivas de seguridad del panel de administración, sin base de datos ni HTTP.

- Segundo factor: TOTP de RFC 6238 (HMAC-SHA1, 6 cifras, pasos de 30 s, ±1 paso de margen),
  compatible con cualquier aplicación de autenticación. El secreto se guarda cifrado con Fernet
  (AES-128-CBC + HMAC-SHA256) y una clave que solo está en el .env del servidor.
- Códigos de recuperación: 8 códigos de un solo uso; se guarda su SHA-256.
- Sesión: identificador aleatorio de 256 bits en una cookie; el servidor guarda su SHA-256.
- CSRF: HMAC del identificador de sesión, así no hay que guardarlo (patrón «synchronizer token»
  sin estado). Se exige en todo lo que no sea GET, además de SameSite=Strict.
"""

import base64
import hashlib
import hmac
import secrets
import struct
import time
from urllib.parse import quote

from cryptography.fernet import Fernet, InvalidToken

DIGITOS = 6
PASO_S = 30
MARGEN_PASOS = 1  # un paso antes y uno después: relojes un poco desajustados
CODIGOS_RECUPERACION = 8


class ClaveNoValida(Exception):
    """ADMIN_CLAVE_CIFRADO no es una clave Fernet (32 bytes en base64 url-safe)."""


# ---------------------------------------------------------------------------------- TOTP


def nuevo_secreto_totp() -> str:
    """160 bits aleatorios en base32 (lo que se teclea o se lee en la aplicación)."""
    return base64.b32encode(secrets.token_bytes(20)).decode()


def codigo_totp(secreto: str, paso: int) -> str:
    """Código de un paso (RFC 4226 §5.3, truncado dinámico)."""
    clave = base64.b32decode(secreto, casefold=True)
    resumen = hmac.new(clave, struct.pack(">Q", paso), hashlib.sha1).digest()
    desplazamiento = resumen[-1] & 0x0F
    numero = struct.unpack(">I", resumen[desplazamiento : desplazamiento + 4])[0] & 0x7FFFFFFF
    return str(numero % 10**DIGITOS).zfill(DIGITOS)


def paso_actual(momento: float | None = None) -> int:
    return int((time.time() if momento is None else momento) // PASO_S)


def verificar_totp(
    secreto: str, codigo: str, ultimo_paso: int, momento: float | None = None
) -> int | None:
    """Devuelve el paso aceptado o None. Un paso igual o anterior al último usado no vale:
    un código interceptado no se puede reutilizar (RFC 6238 §5.2)."""
    codigo = codigo.strip().replace(" ", "")
    if len(codigo) != DIGITOS or not codigo.isdigit():
        return None
    actual = paso_actual(momento)
    for paso in range(actual - MARGEN_PASOS, actual + MARGEN_PASOS + 1):
        if paso > ultimo_paso and hmac.compare_digest(codigo_totp(secreto, paso), codigo):
            return paso
    return None


def uri_totp(secreto: str, usuario: str, emisor: str = "Rastro Admin") -> str:
    """URI otpauth:// que entienden las aplicaciones de autenticación."""
    etiqueta = quote(f"{emisor}:{usuario}")
    return f"otpauth://totp/{etiqueta}?secret={secreto}&issuer={quote(emisor)}&digits={DIGITOS}"


# -------------------------------------------------------------------- cifrado del secreto


def _fernet(clave: str) -> Fernet:
    try:
        return Fernet(clave.encode())
    except (ValueError, TypeError) as error:
        raise ClaveNoValida("ADMIN_CLAVE_CIFRADO no es una clave Fernet válida") from error


def nueva_clave_cifrado() -> str:
    return Fernet.generate_key().decode()


def cifrar(clave: str, texto: str) -> str:
    return _fernet(clave).encrypt(texto.encode()).decode()


def descifrar(clave: str, cifrado: str) -> str:
    try:
        return _fernet(clave).decrypt(cifrado.encode()).decode()
    except InvalidToken as error:
        raise ClaveNoValida("El secreto no se descifra con ADMIN_CLAVE_CIFRADO") from error


# --------------------------------------------------------------- códigos de recuperación


def nuevos_codigos_recuperacion() -> list[str]:
    """Códigos del tipo «k7m2p-9xq4t» (50 bits): se muestran una vez y se guardan aparte."""
    alfabeto = "abcdefghjkmnpqrstuvwxyz23456789"  # sin 0/o, 1/l/i
    return [
        "-".join("".join(secrets.choice(alfabeto) for _ in range(5)) for _ in range(2))
        for _ in range(CODIGOS_RECUPERACION)
    ]


def hash_de_codigo(codigo: str) -> str:
    return hashlib.sha256(codigo.strip().lower().encode()).hexdigest()


def es_codigo_recuperacion(texto: str) -> bool:
    t = texto.strip().lower()
    return len(t) == 11 and t[5] == "-" and t.replace("-", "").isalnum()


# ------------------------------------------------------------------------ sesión y CSRF


def nuevo_id_sesion() -> str:
    return secrets.token_urlsafe(32)


def hash_de_sesion(identificador: str) -> str:
    return hashlib.sha256(identificador.encode()).hexdigest()


def token_csrf(clave: str, hash_sesion: str) -> str:
    llave = hashlib.sha256(b"rastro-admin-csrf:" + clave.encode()).digest()
    return hmac.new(llave, hash_sesion.encode(), hashlib.sha256).hexdigest()


def csrf_correcto(clave: str, hash_sesion: str, recibido: str) -> bool:
    return hmac.compare_digest(token_csrf(clave, hash_sesion), recibido or "")


# ------------------------------------------------------- entrada en dos pasos (Safari)

PASO_INTERMEDIO_S = 300  # 5 minutos para escribir el código tras la contraseña


def _llave_paso(clave: str) -> bytes:
    return hashlib.sha256(b"rastro-admin-paso:" + clave.encode()).digest()


def token_paso(clave: str, admin_id: int, momento: float | None = None) -> str:
    """«contraseña correcta, falta el código»: id del administrador, caducidad y un valor
    aleatorio, firmados con HMAC. Solo vale para el segundo paso y durante 5 minutos."""
    caduca = int((time.time() if momento is None else momento) + PASO_INTERMEDIO_S)
    cuerpo = f"{admin_id}.{caduca}.{secrets.token_urlsafe(12)}"
    firma = hmac.new(_llave_paso(clave), cuerpo.encode(), hashlib.sha256).hexdigest()
    return f"{cuerpo}.{firma}"


def leer_token_paso(clave: str, token: str | None, momento: float | None = None) -> int | None:
    if not token or len(token) > 200 or token.count(".") != 3:
        return None
    cuerpo, _, firma = token.rpartition(".")
    esperada = hmac.new(_llave_paso(clave), cuerpo.encode(), hashlib.sha256).hexdigest()
    if not hmac.compare_digest(esperada, firma):
        return None
    admin_id, caduca, _ = cuerpo.split(".")
    if not (admin_id.isdigit() and caduca.isdigit()):
        return None
    if int(caduca) <= (time.time() if momento is None else momento):
        return None
    return int(admin_id)


# ------------------------------------------------------------------------ minimización


def enmascarar_email(email: str) -> str:
    """«javier@gmail.com» → «ja****@g****.com». Basta para distinguir cuentas sin exponerlas."""
    local, _, dominio = email.partition("@")
    nombre, punto, tld = dominio.rpartition(".")
    if not punto:
        nombre, tld = dominio, ""
    def tapar(parte: str, visibles: int) -> str:
        # Siempre cuatro puntos: tampoco se revela la longitud.
        return parte[:visibles] + "•" * 4
    return f"{tapar(local, 2)}@{tapar(nombre, 1)}{'.' + tld if tld else ''}"
