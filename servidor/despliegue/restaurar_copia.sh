#!/usr/bin/env bash
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
#
# Restaura una copia de copia_seguridad.sh en la plataforma (S06). Borra los datos actuales:
#
#   bash despliegue/restaurar_copia.sh /var/backups/plataforma/plataforma-AAAAMMDD-HHMMSS.dump
#
# Para la API y Grafana mientras restaura, recrea el esquema desde la copia y vuelve a arrancar
# todo; la tarea de migraciones vuelve a crear los usuarios de la API y de Grafana con las claves
# del .env (las de la copia pueden ser de otra máquina).
set -euo pipefail

COPIA="${1:-}"
[[ -f "$COPIA" ]] || { echo "Uso: $0 <fichero.dump> (ejecutar en la carpeta de la plataforma)" >&2; exit 1; }
[[ -f .env ]] || { echo "Ejecutar en la carpeta de la plataforma (falta .env)." >&2; exit 1; }

read -r -p "Se borrarán los datos actuales de la plataforma. Escribe «restaurar» para seguir: " r
[[ "$r" == restaurar ]] || { echo "Cancelado."; exit 1; }

docker compose --env-file .env stop caddy api grafana
docker compose --env-file .env exec -T postgres \
	sh -c 'pg_restore --clean --if-exists --no-owner --role="$POSTGRES_USER" --exit-on-error --single-transaction --username="$POSTGRES_USER" --dbname="$POSTGRES_DB"' \
	<"$COPIA"
docker compose --env-file .env up -d --wait
echo "Restaurada $COPIA."
