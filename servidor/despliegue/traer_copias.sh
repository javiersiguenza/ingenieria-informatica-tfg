#!/usr/bin/env bash
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
#
# Trae al Mac las copias de seguridad del VPS (S06): una segunda copia fuera del proveedor, sin
# coste. Se ejecuta a mano desde el Mac, p. ej. una vez por semana:
#
#   bash servidor/despliegue/traer_copias.sh <destino-ssh> [carpeta]   (por defecto ~/CopiasPlataformaTFG)
#
# La carpeta queda fuera del repositorio y de iCloud: las copias tienen emails de las cuentas y no
# deben acabar ni en git ni en otro servicio en la nube. Se borran del Mac las que ya caducaron en
# el VPS (--delete), así el plazo de conservación es el mismo en los dos sitios.
set -euo pipefail
DESTINO="${1:-}"
CARPETA="${2:-$HOME/CopiasPlataformaTFG}"
[[ -n "$DESTINO" ]] || { echo "Uso: $0 <destino-ssh> [carpeta]" >&2; exit 1; }
case "$CARPETA" in
	*"Mobile Documents"*|*iCloud*) echo "No guardar las copias en iCloud." >&2; exit 1 ;;
esac
umask 077
mkdir -p "$CARPETA" && chmod 700 "$CARPETA"
# Sin --chmod (el rsync de macOS no admite F600): los permisos los pone umask.
rsync -rt --delete "$DESTINO:/var/backups/plataforma/" "$CARPETA/"
ls -lh "$CARPETA" | tail -n +2
