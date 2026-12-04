# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Inicio de sesión, sesiones y segundo factor del panel de administración.

Entrar exige usuario y contraseña y, después, el código TOTP (o uno de recuperación) en una
página aparte, como hacen la mayoría de los servicios: así Safari propone el código de la app
Contraseñas. Entre los dos pasos solo hay una cookie firmada que caduca a los 5 minutos y no
sirve para nada más. Tras 5 fallos (de contraseña o de código) el administrador queda bloqueado
15 minutos, y además hay un límite por IP.
"""

import uuid
from dataclasses import dataclass
from datetime import datetime, timedelta

from sqlalchemy import delete, select, update
from sqlalchemy.orm import Session

from plataforma import seguridad as seguridad_api
from plataforma.admin import seguridad
from plataforma.admin.auditoria import auditar
from plataforma.admin.configuracion import AjustesAdmin
from plataforma.modelos import Administrador, SesionAdmin


@dataclass(frozen=True)
class AdminEnSesion:
    id: int
    usuario: str
    hash_sesion: str
    verificada_hasta: datetime | None = None

    def verificada(self) -> bool:
        """Verificado hace poco: las acciones críticas no piden otro código."""
        return self.verificada_hasta is not None and self.verificada_hasta > seguridad_api.ahora()


class AccesoDenegado(Exception):
    """Credenciales incorrectas o administrador bloqueado. El mensaje es igual en los dos casos
    salvo para el bloqueo temporal, que no revela nada que no se sepa ya tras fallar."""

    def __init__(self, mensaje: str = "Usuario, contraseña o código incorrectos") -> None:
        super().__init__(mensaje)
        self.mensaje = mensaje


def comprobar_segundo_factor(
    bd: Session, ajustes: AjustesAdmin, admin: Administrador, codigo: str
) -> bool:
    """TOTP (avanza el último paso usado) o código de recuperación (se gasta). Sin commit."""
    if seguridad.es_codigo_recuperacion(codigo):
        resumen = seguridad.hash_de_codigo(codigo)
        if resumen in admin.codigos_recuperacion:
            admin.codigos_recuperacion = [c for c in admin.codigos_recuperacion if c != resumen]
            return True
        return False
    secreto = seguridad.descifrar(ajustes.clave_cifrado, admin.totp_cifrado)
    paso = seguridad.verificar_totp(secreto, codigo, admin.totp_ultimo_paso)
    if paso is None:
        return False
    admin.totp_ultimo_paso = paso
    return True


def comprobar_contrasena(
    bd: Session, ajustes: AjustesAdmin, usuario: str, contrasena: str, ip: str | None
) -> Administrador:
    """Primer paso: usuario y contraseña. Devuelve el administrador (bloqueado para la
    transacción) o lanza AccesoDenegado. Un fallo cuenta para el bloqueo."""
    momento = seguridad_api.ahora()
    usuario = usuario.strip().lower()[:32]
    admin = bd.scalar(
        select(Administrador).where(Administrador.usuario == usuario).with_for_update()
    )
    # Siempre se calcula el Argon2id, exista o no el usuario: mismo tiempo de respuesta.
    hash_guardado = admin.hash_contrasena if admin and admin.activo else None
    clave_ok = seguridad_api.contrasena_correcta(hash_guardado, contrasena)
    _rechazar_si_bloqueado(bd, admin, momento, ip)
    if not clave_ok:
        _fallo(bd, ajustes, admin, momento, ip)
    if seguridad_api.hay_que_actualizar_hash(admin.hash_contrasena):
        admin.hash_contrasena = seguridad_api.hash_de_contrasena(contrasena)
    return admin


def _rechazar_si_bloqueado(bd: Session, admin, momento: datetime, ip: str | None) -> None:
    if admin is not None and admin.bloqueado_hasta and admin.bloqueado_hasta > momento:
        auditar(bd, "entrar_fallido", administrador=admin.usuario, resultado="rechazado", ip=ip,
                motivo="bloqueado temporalmente")
        bd.commit()
        raise AccesoDenegado("Demasiados intentos fallidos. Espera unos minutos")


def _fallo(bd: Session, ajustes: AjustesAdmin, admin, momento: datetime, ip: str | None):
    if admin is not None:
        admin.fallos += 1
        if admin.fallos >= ajustes.fallos_hasta_bloqueo:
            admin.fallos = 0
            admin.bloqueado_hasta = momento + timedelta(minutes=ajustes.minutos_bloqueo)
    # Solo se anota el nombre si es de un administrador: lo tecleado podría ser una
    # contraseña escrita en el campo equivocado.
    auditar(bd, "entrar_fallido", administrador=admin.usuario if admin else None,
            resultado="rechazado", ip=ip)
    bd.commit()
    raise AccesoDenegado()


def completar_entrada(
    bd: Session, ajustes: AjustesAdmin, admin: Administrador, codigo: str, ip: str | None
) -> str:
    """Segundo paso: código TOTP o de recuperación. Devuelve el identificador de la sesión
    nueva (para la cookie) o lanza AccesoDenegado. Un fallo cuenta para el bloqueo."""
    momento = seguridad_api.ahora()
    if not comprobar_segundo_factor(bd, ajustes, admin, codigo):
        _fallo(bd, ajustes, admin, momento, ip)
    admin.fallos = 0
    admin.bloqueado_hasta = None
    admin.ultimo_acceso = momento
    identificador = seguridad.nuevo_id_sesion()
    bd.add(
        SesionAdmin(
            hash_id=seguridad.hash_de_sesion(identificador),
            administrador_id=admin.id,
            creada=momento,
            ultimo_uso=momento,
            caduca=momento + timedelta(hours=ajustes.horas_maximas),
            verificada_hasta=_verificada_hasta(ajustes, momento),
        )
    )
    # De paso se limpian las sesiones caducadas de cualquier administrador.
    bd.execute(delete(SesionAdmin).where(SesionAdmin.caduca <= momento))
    auditar(bd, "entrar", administrador=admin.usuario, ip=ip)
    bd.commit()
    return identificador


def admin_del_paso(
    bd: Session, ajustes: AjustesAdmin, admin_id: int, ip: str | None
) -> Administrador:
    """Administrador que superó el primer paso, si sigue activo y sin bloquear."""
    admin = bd.scalar(select(Administrador).where(Administrador.id == admin_id)
                      .with_for_update())
    if admin is None or not admin.activo:
        raise AccesoDenegado()
    _rechazar_si_bloqueado(bd, admin, seguridad_api.ahora(), ip)
    return admin


def entrar(
    bd: Session,
    ajustes: AjustesAdmin,
    usuario: str,
    contrasena: str,
    codigo: str,
    ip: str | None,
) -> str:
    """Los dos pasos a la vez (usuario, contraseña y código en el mismo formulario)."""
    admin = comprobar_contrasena(bd, ajustes, usuario, contrasena, ip)
    return completar_entrada(bd, ajustes, admin, codigo, ip)


def sesion_actual(
    bd: Session, ajustes: AjustesAdmin, identificador: str | None, renovar: bool = True
) -> AdminEnSesion | None:
    """La sesión de la cookie, si sigue viva. Renueva el plazo de inactividad salvo con
    renovar=False (canal en directo: tener la pestaña abierta no es actividad)."""
    if not identificador or len(identificador) > 100:
        return None
    momento = seguridad_api.ahora()
    resumen = seguridad.hash_de_sesion(identificador)
    fila = bd.execute(
        select(SesionAdmin.ultimo_uso, SesionAdmin.caduca, SesionAdmin.verificada_hasta,
               Administrador.id,
               Administrador.usuario, Administrador.activo)
        .join(Administrador, Administrador.id == SesionAdmin.administrador_id)
        .where(SesionAdmin.hash_id == resumen)
    ).one_or_none()
    if fila is None:
        return None
    inactiva = fila.ultimo_uso + timedelta(minutes=ajustes.minutos_inactividad) <= momento
    if fila.caduca <= momento or inactiva or not fila.activo:
        bd.execute(delete(SesionAdmin).where(SesionAdmin.hash_id == resumen))
        bd.commit()
        return None
    if renovar and momento - fila.ultimo_uso > timedelta(seconds=30):  # no en cada petición
        bd.execute(
            update(SesionAdmin).where(SesionAdmin.hash_id == resumen).values(ultimo_uso=momento)
        )
        bd.commit()
    return AdminEnSesion(fila.id, fila.usuario, resumen, fila.verificada_hasta)


def sesion_viva(bd: Session, ajustes: AjustesAdmin, hash_sesion: str) -> bool:
    """¿Sigue valiendo la sesión? Sin renovar el plazo de inactividad: lo usa el canal en
    directo, que no debe mantener abierta una sesión por tener una pestaña abierta."""
    momento = seguridad_api.ahora()
    fila = bd.execute(
        select(SesionAdmin.ultimo_uso, SesionAdmin.caduca, Administrador.activo)
        .join(Administrador, Administrador.id == SesionAdmin.administrador_id)
        .where(SesionAdmin.hash_id == hash_sesion)
    ).one_or_none()
    return bool(
        fila and fila.activo and fila.caduca > momento
        and fila.ultimo_uso + timedelta(minutes=ajustes.minutos_inactividad) > momento
    )


def salir(bd: Session, admin: AdminEnSesion, ip: str | None) -> None:
    bd.execute(delete(SesionAdmin).where(SesionAdmin.hash_id == admin.hash_sesion))
    auditar(bd, "salir", administrador=admin.usuario, ip=ip)
    bd.commit()


def reautenticar(bd: Session, ajustes: AjustesAdmin, admin: AdminEnSesion, codigo: str) -> bool:
    """Código TOTP para una acción crítica (borrar, bloquear, ver un email…).

    Si la sesión se verificó hace menos de `minutos_verificado` (al entrar o con el código de
    otra acción), no hace falta: como el «modo sudo» de GitHub. Un código correcto renueva el
    plazo. Si es correcto no hace commit: el paso usado se guarda con la acción. Si no, cuenta
    como un fallo más (commit): tras 5 se cierran todas las sesiones del administrador y queda
    bloqueado 15 minutos, así una sesión robada no sirve para adivinar códigos."""
    fila = bd.scalar(
        select(Administrador).where(Administrador.id == admin.id).with_for_update()
    )
    if fila is None:
        return False
    if admin.verificada():
        return True
    if comprobar_segundo_factor(bd, ajustes, fila, codigo):
        fila.fallos = 0
        bd.execute(
            update(SesionAdmin).where(SesionAdmin.hash_id == admin.hash_sesion)
            .values(verificada_hasta=_verificada_hasta(ajustes, seguridad_api.ahora()))
        )
        return True
    fila.fallos += 1
    if fila.fallos >= ajustes.fallos_hasta_bloqueo:
        fila.fallos = 0
        fila.bloqueado_hasta = seguridad_api.ahora() + timedelta(minutes=ajustes.minutos_bloqueo)
        bd.execute(delete(SesionAdmin).where(SesionAdmin.administrador_id == fila.id))
    bd.commit()
    return False


def _verificada_hasta(ajustes: AjustesAdmin, momento: datetime) -> datetime | None:
    if ajustes.minutos_verificado <= 0:
        return None
    return momento + timedelta(minutes=ajustes.minutos_verificado)


def ahora() -> datetime:
    return seguridad_api.ahora()


def es_uuid(texto: str) -> bool:
    try:
        uuid.UUID(texto)
    except ValueError:
        return False
    return True
