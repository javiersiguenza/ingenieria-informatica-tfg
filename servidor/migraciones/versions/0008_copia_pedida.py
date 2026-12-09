# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Copias de seguridad pedidas desde el panel (A07).

Revisión: 0008
Anterior: 0007

La página Operaciones del panel permite pedir una copia de la base de datos. La petición se
audita como «copia_pedir»: solo cambia la lista de acciones que admite la auditoría. Los permisos
no cambian (el panel ya podía insertar en la auditoría y sigue sin poder hacer la copia él mismo).
"""

from alembic import op

revision = "0008"
down_revision = "0007"
branch_labels = None
depends_on = None

ACCIONES_ANTES = (
    "entrar", "entrar_fallido", "salir", "cuenta_bloquear", "cuenta_desbloquear",
    "cuenta_cerrar_sesiones", "cuenta_borrar", "cuenta_ver_email", "cuenta_exportar",
    "instalacion_borrar", "escenario_crear", "escenario_renombrar", "escenario_archivar",
    "escenario_restaurar", "busqueda_excluir", "busqueda_incluir", "evaluacion_exportar",
    "metricas_cerrar", "metricas_abrir", "configuracion_app",
)


def upgrade() -> None:
    op.drop_constraint("ck_auditoria_accion_valida", "auditoria")
    lista = ", ".join(f"'{v}'" for v in (*ACCIONES_ANTES, "copia_pedir"))
    op.create_check_constraint("accion_valida", "auditoria", f"accion IN ({lista})")


def downgrade() -> None:
    # La auditoría no admite borrados ni cambios: si ya hay entradas «copia_pedir», la lista
    # anterior no se podría restaurar. La acción se conserva en la restricción.
    pass
