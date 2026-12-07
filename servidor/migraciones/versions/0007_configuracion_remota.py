# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Configuración remota de la app (A08).

Revisión: 0007
Anterior: 0006

Tres ajustes nuevos en «configuracion», que el panel cambia y la API publica sin autenticación en
GET /v1/configuracion: mensaje de mantenimiento, versión mínima recomendada y valor por defecto de
la comprobación automática con el modelo de visión. La acción del panel que los cambia se audita
como «configuracion_app». Los permisos no cambian: el panel ya podía modificar el valor de las
filas existentes y la API ya podía leer la tabla.
"""

from alembic import op

revision = "0007"
down_revision = "0006"
branch_labels = None
depends_on = None

CLAVES_NUEVAS = {
    "app_mantenimiento": '""',
    "app_version_minima": '""',
    "app_comprobacion_vlm": "true",
}
ACCIONES_ANTES = (
    "entrar", "entrar_fallido", "salir", "cuenta_bloquear", "cuenta_desbloquear",
    "cuenta_cerrar_sesiones", "cuenta_borrar", "cuenta_ver_email", "cuenta_exportar",
    "instalacion_borrar", "escenario_crear", "escenario_renombrar", "escenario_archivar",
    "escenario_restaurar", "busqueda_excluir", "busqueda_incluir", "evaluacion_exportar",
    "metricas_cerrar", "metricas_abrir",
)


def _reemplazar(tabla: str, columna: str, nombre: str, valores) -> None:
    op.drop_constraint(f"ck_{tabla}_{nombre}", tabla)
    lista = ", ".join(f"'{v}'" for v in valores)
    op.create_check_constraint(nombre, tabla, f"{columna} IN ({lista})")


def upgrade() -> None:
    _reemplazar("configuracion", "clave", "clave_valida", ("metricas_cerradas", *CLAVES_NUEVAS))
    _reemplazar("auditoria", "accion", "accion_valida", (*ACCIONES_ANTES, "configuracion_app"))
    for clave, valor in CLAVES_NUEVAS.items():
        op.execute(
            f"INSERT INTO configuracion (clave, valor) VALUES ('{clave}', '{valor}'::jsonb)"
        )


def downgrade() -> None:
    lista = ", ".join(f"'{c}'" for c in CLAVES_NUEVAS)
    op.execute(f"DELETE FROM configuracion WHERE clave IN ({lista})")
    _reemplazar("configuracion", "clave", "clave_valida", ("metricas_cerradas",))
    # La auditoría no admite borrados ni cambios: si ya hay entradas «configuracion_app», la lista
    # anterior no se podría restaurar. La acción se conserva en la restricción.
