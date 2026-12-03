#!/usr/bin/env bash
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
#
# Crea el .env del VPS (S06) con contraseñas y claves aleatorias. Se ejecuta en el VPS, una vez:
#
#   bash despliegue/generar_env.sh plataforma.ejemplo.es [fichero]     (por defecto ./.env)
#
# Los secretos se generan en la propia máquina y no salen de ella, salvo la contraseña de la web
# de Grafana, que se muestra una sola vez para guardarla en el gestor de contraseñas.
# No sobrescribe un .env existente: cambiar JWT_SECRETO cierra todas las sesiones y cambiar las
# claves de PostgreSQL dejaría la base de datos inaccesible.
set -euo pipefail

DOMINIO="${1:-}"
DESTINO="${2:-.env}"
if [[ ! "$DOMINIO" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$ ]]; then
	echo "Uso: $0 <nombre-público> [fichero]   (p. ej. plataforma.ejemplo.es)" >&2
	exit 1
fi
if [[ -e "$DESTINO" ]]; then
	echo "$DESTINO ya existe: no se sobrescribe." >&2
	exit 1
fi

# Hexadecimal: las claves van dentro de URL de conexión y no admiten caracteres especiales.
hex() { openssl rand -hex "$1"; }
CLAVE_GRAFANA_WEB="$(hex 20)"

umask 077
cat >"$DESTINO" <<EOF
# TFG — Grado en Ingeniería Informática, UNIR · .env del VPS, generado el $(date +%F) por
# despliegue/generar_env.sh. No se versiona ni se copia fuera del VPS. Ver .env.ejemplo.
COMPOSE_FILE=compose.yml:compose.vps.yml
DOMINIO=$DOMINIO
POSTGRES_USER=plataforma
POSTGRES_PASSWORD=$(hex 24)
POSTGRES_DB=plataforma
JWT_SECRETO=$(openssl rand -base64 48 | tr -d '\n')
API_DOCUMENTACION=0
API_BD_USUARIO=api
API_BD_CLAVE=$(hex 24)
GRAFANA_BD_USUARIO=grafana_lector
GRAFANA_BD_CLAVE=$(hex 24)
ADMIN_BD_USUARIO=panel_admin
ADMIN_BD_CLAVE=$(hex 24)
ADMIN_CLAVE_CIFRADO=$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '\n')
GRAFANA_ADMIN_USUARIO=supervisor
GRAFANA_ADMIN_CLAVE=$CLAVE_GRAFANA_WEB
EOF

echo "Creado $DESTINO (permisos 600)."
echo
echo "Paneles: https://$DOMINIO/paneles/"
echo "  usuario:    supervisor"
echo "  contraseña: $CLAVE_GRAFANA_WEB"
echo "Guárdala ahora en tu gestor de contraseñas: no se vuelve a mostrar (está en $DESTINO)."
echo
echo "Panel de administración: crea tu usuario tras el primer despliegue con"
echo "  docker compose --env-file .env run --rm migraciones python -m plataforma.admin.consola crear <usuario>"
