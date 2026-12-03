# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Sesión del panel recién verificada («modo sudo»).

Revisión: 0006
Anterior: 0005

sesion_admin.verificada_hasta: tras entrar o tras dar un código en una acción crítica, durante
unos minutos las acciones críticas de esa sesión no piden otro código (siguen pidiendo motivo y,
para borrar, la confirmación tecleada). El rol del panel solo puede cambiar esa columna.
"""

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects.postgresql import TIMESTAMP

revision = "0006"
down_revision = "0005"
branch_labels = None
depends_on = None

ROL_ADMIN = "admin_gestion"


def upgrade() -> None:
    op.add_column("sesion_admin", sa.Column("verificada_hasta", TIMESTAMP(timezone=True)))
    op.execute(f"GRANT UPDATE (verificada_hasta) ON sesion_admin TO {ROL_ADMIN}")


def downgrade() -> None:
    op.execute(f"REVOKE UPDATE (verificada_hasta) ON sesion_admin FROM {ROL_ADMIN}")
    op.drop_column("sesion_admin", "verificada_hasta")
