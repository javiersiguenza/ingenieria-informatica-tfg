# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Configuración leída del entorno (nunca del repositorio)."""

import os


def url_bd() -> str:
    """URL de SQLAlchemy de la base de datos, p. ej. postgresql+psycopg://usuario:clave@host/bd."""
    url = os.environ.get("BD_URL")
    if not url:
        raise RuntimeError("Falta la variable de entorno BD_URL (ver servidor/.env.ejemplo)")
    return url
