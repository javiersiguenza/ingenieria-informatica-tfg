# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Ajustes del panel de administración, leídos del entorno."""

import os
from dataclasses import dataclass
from zoneinfo import ZoneInfo

from plataforma.admin import seguridad
from plataforma.configuracion import url_bd


@dataclass(frozen=True)
class AjustesAdmin:
    bd_url: str
    # Clave Fernet que cifra los secretos TOTP y firma los tokens CSRF.
    clave_cifrado: str
    # Nombres de servidor admitidos (cabecera Host): frena el «DNS rebinding». En el VPS, el
    # dominio de la plataforma; por defecto, solo localhost.
    hosts: tuple[str, ...] = ("localhost", "127.0.0.1")
    # Cookie __Host- con Secure. Chrome, Edge y Firefox la aceptan en http://localhost.
    cookie_segura: bool = True
    minutos_inactividad: int = 30
    horas_maximas: int = 8
    intentos_por_minuto: int = 10  # por IP, en /entrar
    fallos_hasta_bloqueo: int = 5  # por administrador
    minutos_bloqueo: int = 15
    # Tras entrar o dar un código, minutos en que las acciones críticas no piden otro (0 = siempre).
    minutos_verificado: int = 15
    # Servicios que se vigilan desde Inicio (vacío = sin vigilar, p. ej. en las pruebas).
    url_api: str = ""
    url_grafana: str = ""
    caddy: str = ""  # «caddy:443»: de ahí se lee la caducidad del certificado
    url_loki: str = ""  # almacén de registros (A05); vacío = sin visor de registros
    dominio: str = ""
    dir_copias: str = ""
    # Historiales de copias y de despliegues que escriben los scripts del servidor (A07).
    dir_estado: str = ""
    # Única carpeta de la máquina en la que el panel escribe: la petición de una copia.
    dir_peticiones: str = ""
    objetivo_busquedas: int = 60  # OE9
    # Ruta bajo la que se publica detrás de Caddy («/admin»); vacío = en la raíz.
    prefijo: str = ""
    # Zona horaria en que se muestran las horas y se cuentan los días («hoy», barras por día).
    zona: str = "Europe/Madrid"

    def __post_init__(self) -> None:
        seguridad.cifrar(self.clave_cifrado, "comprobación")  # ClaveNoValida si no sirve
        prefijo = self.prefijo.strip().rstrip("/")
        if prefijo and (not prefijo.startswith("/") or not prefijo[1:].replace("-", "").isalnum()):
            raise ValueError("ADMIN_PREFIJO debe ser del tipo «/admin»")
        object.__setattr__(self, "prefijo", prefijo)
        ZoneInfo(self.zona)  # ZoneInfoNotFoundError si no existe

    @property
    def nombre_cookie(self) -> str:
        return "__Host-rastro_admin" if self.cookie_segura else "rastro_admin"

    @property
    def nombre_cookie_paso(self) -> str:
        """Cookie entre la contraseña y el código (5 minutos)."""
        return self.nombre_cookie + "_paso"

    @classmethod
    def del_entorno(cls) -> "AjustesAdmin":
        e = os.environ.get
        hosts = tuple(h.strip() for h in e("ADMIN_HOSTS", "localhost,127.0.0.1").split(","))
        return cls(
            bd_url=url_bd(),
            clave_cifrado=e("ADMIN_CLAVE_CIFRADO", ""),
            hosts=tuple(h for h in hosts if h),
            cookie_segura=e("ADMIN_COOKIE_SEGURA", "1") == "1",
            url_api=e("ADMIN_URL_API", ""),
            url_grafana=e("ADMIN_URL_GRAFANA", ""),
            caddy=e("ADMIN_CADDY", ""),
            url_loki=e("ADMIN_URL_LOKI", ""),
            dominio=e("DOMINIO", ""),
            dir_copias=e("ADMIN_DIR_COPIAS", ""),
            dir_estado=e("ADMIN_DIR_ESTADO", ""),
            dir_peticiones=e("ADMIN_DIR_PETICIONES", ""),
            prefijo=e("ADMIN_PREFIJO", ""),
            zona=e("ADMIN_ZONA", "Europe/Madrid"),
        )
