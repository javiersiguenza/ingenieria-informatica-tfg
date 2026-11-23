# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Configuración leída del entorno (nunca del repositorio)."""

import os
from dataclasses import dataclass


def url_bd() -> str:
    """URL de SQLAlchemy de la base de datos, p. ej. postgresql+psycopg://usuario:clave@host/bd."""
    url = os.environ.get("BD_URL")
    if not url:
        raise RuntimeError("Falta la variable de entorno BD_URL (ver servidor/.env.ejemplo)")
    return url


@dataclass(frozen=True)
class Ajustes:
    """Ajustes de la API. Los plazos de los tokens son los de la decisión AD-15."""

    bd_url: str
    # Clave con la que se firman los JWT de acceso (HS256): al menos 32 bytes aleatorios.
    jwt_secreto: str
    minutos_acceso: int = 15
    dias_refresco: int = 30
    # Límites por dirección IP en las rutas sin autenticación (arquitectura.md §8.2).
    altas_por_hora: int = 5
    intentos_por_minuto: int = 10  # inicio de sesión y refresco
    # Inicios de sesión fallidos admitidos para un mismo email en 15 minutos, venga de donde venga.
    fallos_por_email: int = 10
    # Métricas: registros de instalaciones por hora e IP, y lotes por minuto e instalación.
    dispositivos_por_hora: int = 10
    lotes_por_minuto: int = 30
    # Fin de la evaluación (S09): no se registran instalaciones ni se aceptan métricas.
    metricas_cerradas: bool = False
    # /v1/docs y /v1/openapi.json: solo en desarrollo.
    documentacion: bool = False

    def __post_init__(self) -> None:
        if len(self.jwt_secreto.encode()) < 32:
            raise RuntimeError(
                "JWT_SECRETO debe tener al menos 32 bytes (p. ej. openssl rand -base64 48)"
            )

    @classmethod
    def del_entorno(cls) -> "Ajustes":
        return cls(
            bd_url=url_bd(),
            jwt_secreto=os.environ.get("JWT_SECRETO", ""),
            metricas_cerradas=os.environ.get("METRICAS_CERRADAS", "0") == "1",
            documentacion=os.environ.get("API_DOCUMENTACION", "0") == "1",
        )
