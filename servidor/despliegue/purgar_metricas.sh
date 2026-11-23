#!/usr/bin/env bash
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
#
# Purga de las métricas al cerrar la evaluación (S09, apartado 4.1.5). En el VPS, una vez, cuando
# los resultados ya estén analizados. No se puede deshacer:
#
#   cd ~/plataforma && bash despliegue/purgar_metricas.sh
#
# 1. Cierra la recepción: METRICAS_CERRADAS=1 en .env. Si no, la app volvería a registrarse.
# 2. Guarda los resultados agregados en ~/resultados_agregados-<fecha>.csv y pide confirmación.
# 3. Borra todas las métricas (plataforma.purga). Las cuentas no se tocan.
# 4. Hace una copia de seguridad nueva y borra las anteriores, que aún tienen las métricas.
# Después, en el Mac: traer_copias.sh, que borra allí las copias antiguas.
set -euo pipefail
COPIAS="${COPIAS:-/var/backups/plataforma}"
[[ -f .env && -f compose.yml ]] || { echo "Ejecutar en la carpeta de la plataforma." >&2; exit 1; }
# </dev/null: si no, «run» se quedaría con la respuesta del teclado.
purga() { docker compose --env-file .env run --rm -T --no-deps migraciones python -m plataforma.purga "$@" </dev/null; }

echo "Métricas guardadas:"
purga contar
read -r -p "Se borrarán todas, también de las copias de seguridad. Escribe «purgar» para seguir: " r
[[ "$r" == purgar ]] || { echo "Cancelado: no se ha cambiado nada."; exit 1; }

umask 077
sed -i.anterior '/^METRICAS_CERRADAS=/d' .env && rm -f .env.anterior
# Por si el fichero no acaba en salto de línea.
[[ -z "$(tail -c 1 .env)" ]] || echo >>.env
echo "METRICAS_CERRADAS=1" >>.env
docker compose --env-file .env up -d --wait --no-deps api

AGREGADOS="$HOME/resultados_agregados-$(date +%Y%m%d-%H%M%S).csv"
purga agregar >"$AGREGADOS"
echo "Resultados agregados: $AGREGADOS ($(wc -l <"$AGREGADOS") líneas)"
purga purgar --confirmar

# La copia nueva, ya sin métricas, se hace antes de borrar las otras.
MARCA="$(mktemp)"
trap 'rm -f "$MARCA"' EXIT
sleep 1
bash despliegue/copia_seguridad.sh "$PWD" "$COPIAS"
find "$COPIAS" -maxdepth 1 -name 'plataforma-*.dump*' -type f ! -newer "$MARCA" -print -delete
purga contar
echo "Hecho. Falta: traer_copias.sh en el Mac y revisar las copias automáticas de OVHcloud."
