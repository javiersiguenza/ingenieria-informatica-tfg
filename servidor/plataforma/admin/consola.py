# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Gestión de administradores del panel, solo por consola y con el usuario propietario de la
base de datos (el panel no puede crear administradores ni cambiar sus credenciales).

En el VPS, desde ~/plataforma:
    docker compose --env-file .env run --rm migraciones \
        python -m plataforma.admin.consola crear javier
Órdenes: crear, factor (nuevo TOTP y códigos), clave, desbloquear, activar, desactivar, listar.
"""

import argparse
import getpass
import os
import sys

from sqlalchemy import Engine, create_engine, delete, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from plataforma import seguridad as seguridad_api
from plataforma.admin import seguridad
from plataforma.configuracion import url_bd
from plataforma.modelos import Administrador, SesionAdmin

CLAVE_MINIMA = 12


def credenciales_nuevas(clave_cifrado: str) -> tuple[str, str, list[str], list[str]]:
    """(secreto en claro, secreto cifrado, códigos en claro, hashes de los códigos)."""
    secreto = seguridad.nuevo_secreto_totp()
    codigos = seguridad.nuevos_codigos_recuperacion()
    return (secreto, seguridad.cifrar(clave_cifrado, secreto), codigos,
            [seguridad.hash_de_codigo(c) for c in codigos])


def crear(motor: Engine, clave_cifrado: str, usuario: str, contrasena: str):
    """Crea el administrador. Devuelve (secreto TOTP, códigos de recuperación)."""
    if len(contrasena) < CLAVE_MINIMA:
        raise ValueError(f"La contraseña debe tener al menos {CLAVE_MINIMA} caracteres")
    secreto, cifrado, codigos, hashes = credenciales_nuevas(clave_cifrado)
    with Session(motor) as bd:
        bd.add(Administrador(usuario=usuario, hash_contrasena=seguridad_api.hash_de_contrasena(
            contrasena), totp_cifrado=cifrado, codigos_recuperacion=hashes))
        try:
            bd.commit()
        except IntegrityError:
            raise ValueError("Usuario ya existente o con formato no válido "
                             "(minúsculas, 3–32 caracteres)") from None
    return secreto, codigos


def _admin(bd: Session, usuario: str) -> Administrador:
    admin = bd.scalar(select(Administrador).where(Administrador.usuario == usuario))
    if admin is None:
        raise ValueError(f"No existe el administrador «{usuario}»")
    return admin


def _cerrar_sesiones(bd: Session, admin: Administrador) -> None:
    bd.execute(delete(SesionAdmin).where(SesionAdmin.administrador_id == admin.id))


def nuevo_factor(motor: Engine, clave_cifrado: str, usuario: str):
    secreto, cifrado, codigos, hashes = credenciales_nuevas(clave_cifrado)
    with Session(motor) as bd:
        admin = _admin(bd, usuario)
        admin.totp_cifrado, admin.codigos_recuperacion, admin.totp_ultimo_paso = cifrado, hashes, 0
        _cerrar_sesiones(bd, admin)
        bd.commit()
    return secreto, codigos


def cambiar(motor: Engine, usuario: str, **valores) -> None:
    with Session(motor) as bd:
        admin = _admin(bd, usuario)
        for clave, valor in valores.items():
            setattr(admin, clave, valor)
        _cerrar_sesiones(bd, admin)
        bd.commit()


def _pedir_contrasena() -> str:
    primera = getpass.getpass("Contraseña nueva (≥ 12 caracteres): ")
    if primera != getpass.getpass("Repítela: "):
        raise ValueError("Las contraseñas no coinciden")
    return primera


def _mostrar(usuario: str, secreto: str, codigos: list[str]) -> None:
    print(f"\nSegundo factor de «{usuario}». Añádelo a tu aplicación de autenticación:")
    print(f"  clave (introducción manual): {secreto}")
    print(f"  o esta URI: {seguridad.uri_totp(secreto, usuario)}")
    print("\nCódigos de recuperación (un solo uso cada uno). Guárdalos en tu gestor de")
    print("contraseñas: no se vuelven a mostrar.")
    for codigo in codigos:
        print(f"  {codigo}")


def main(argumentos: list[str] | None = None) -> int:
    analizador = argparse.ArgumentParser(description="Administradores de Rastro Admin")
    analizador.add_argument("orden", choices=["crear", "factor", "clave", "desbloquear",
                                              "activar", "desactivar", "listar"])
    analizador.add_argument("usuario", nargs="?")
    args = analizador.parse_args(argumentos)
    motor = create_engine(url_bd())
    clave_cifrado = os.environ.get("ADMIN_CLAVE_CIFRADO", "")
    try:
        if args.orden == "listar":
            with Session(motor) as bd:
                for a in bd.scalars(select(Administrador).order_by(Administrador.id)):
                    print(f"{a.usuario:<20} {'activo' if a.activo else 'desactivado':<12} "
                          f"último acceso: {a.ultimo_acceso or 'nunca'} · "
                          f"{len(a.codigos_recuperacion)} códigos de recuperación")
            return 0
        if not args.usuario:
            raise ValueError("Falta el nombre de usuario")
        usuario = args.usuario.strip().lower()
        if args.orden == "crear":
            seguridad.cifrar(clave_cifrado, "comprobación")
            secreto, codigos = crear(motor, clave_cifrado, usuario, _pedir_contrasena())
            _mostrar(usuario, secreto, codigos)
        elif args.orden == "factor":
            secreto, codigos = nuevo_factor(motor, clave_cifrado, usuario)
            _mostrar(usuario, secreto, codigos)
        elif args.orden == "clave":
            contrasena = _pedir_contrasena()
            if len(contrasena) < CLAVE_MINIMA:
                raise ValueError(f"La contraseña debe tener al menos {CLAVE_MINIMA} caracteres")
            cambiar(motor, usuario, hash_contrasena=seguridad_api.hash_de_contrasena(contrasena))
        elif args.orden == "desbloquear":
            cambiar(motor, usuario, fallos=0, bloqueado_hasta=None)
        else:
            cambiar(motor, usuario, activo=args.orden == "activar")
    except (ValueError, seguridad.ClaveNoValida) as error:
        print(error, file=sys.stderr)
        return 1
    print(f"\nHecho: {args.orden} «{usuario}». Sus sesiones abiertas se han cerrado.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
