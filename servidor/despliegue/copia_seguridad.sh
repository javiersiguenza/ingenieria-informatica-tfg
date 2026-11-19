#!/usr/bin/env bash
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
#
# Copia de seguridad de la base de datos de la plataforma (S06). En el VPS la lanza cada noche
# el temporizador plataforma-copia.timer; también se puede ejecutar a mano:
#
#   bash despliegue/copia_seguridad.sh [carpeta-de-la-plataforma] [carpeta-de-las-copias]
#
# Volcado lógico de PostgreSQL (pg_dump, formato custom, comprimido) hecho con el propietario de
# la base de datos dentro del contenedor: es coherente aunque la API esté escribiendo y se
# restaura en cualquier PostgreSQL ≥ 18. No copia Grafana (sus paneles y su fuente de datos se
# generan desde el repositorio) ni los certificados de Caddy (se vuelven a pedir).
# Conserva DIAS_COPIAS días (14 por defecto). Las copias tienen datos personales (emails de las
# cuentas): permisos 600 y su caducidad forma parte de la conservación de datos (apartado 4.1.5).
set -euo pipefail

PLATAFORMA="${1:-$HOME/plataforma}"
COPIAS="${2:-/var/backups/plataforma}"
DIAS="${DIAS_COPIAS:-14}"

cd "$PLATAFORMA"
umask 077
mkdir -p "$COPIAS"
FICHERO="$COPIAS/plataforma-$(date +%Y%m%d-%H%M%S).dump"
PARCIAL="$FICHERO.parcial"
trap 'rm -f "$PARCIAL"' EXIT

# Las variables POSTGRES_* ya están en el entorno del contenedor: el .env no se lee aquí.
docker compose --env-file .env exec -T postgres \
	sh -c 'pg_dump --format=custom --compress=6 --username="$POSTGRES_USER" --dbname="$POSTGRES_DB"' \
	>"$PARCIAL"

# Un volcado vacío o cortado no debe sustituir a las copias buenas: se comprueba que pg_restore
# puede leer su índice antes de darlo por bueno y de borrar las antiguas.
docker compose --env-file .env exec -T postgres pg_restore --list >/dev/null <"$PARCIAL"
mv "$PARCIAL" "$FICHERO"
trap - EXIT

find "$COPIAS" -maxdepth 1 -name 'plataforma-*.dump' -type f -mtime "+$((DIAS - 1))" -delete
echo "Copia: $FICHERO ($(du -h "$FICHERO" | cut -f1)); se conservan $DIAS días."
