# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Registro de auditoría del panel: cada acción que cambia algo, y cada entrada al panel."""

from sqlalchemy import insert
from sqlalchemy.orm import Session

from plataforma.modelos import Auditoria


def auditar(
    bd: Session,
    accion: str,
    *,
    administrador: str | None,
    objetivo: str | None = None,
    motivo: str | None = None,
    resultado: str = "ok",
    ip: str | None = None,
) -> None:
    """Añade la entrada a la transacción en curso (no hace commit): la acción y su auditoría se
    guardan juntas o no se guarda ninguna."""
    bd.execute(
        insert(Auditoria).values(
            accion=accion,
            administrador=administrador,
            objetivo=(objetivo or None) and objetivo[:120],
            motivo=(motivo or None) and motivo.strip()[:300],
            resultado=resultado,
            ip=ip,
        )
    )
