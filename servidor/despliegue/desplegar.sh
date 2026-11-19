#!/usr/bin/env bash
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
#
# Despliega la plataforma en el VPS desde el Mac (S06):
#
#   bash servidor/despliegue/desplegar.sh <destino-ssh>       (p. ej. tfg-vps, de ~/.ssh/config)
#
# Copia con rsync la carpeta servidor/ del repositorio (sin .env, pruebas ni cachés) a
# ~/plataforma del VPS, construye allí la imagen y levanta la composición. El VPS no necesita
# acceso al repositorio (es privado hasta el depósito) ni guarda ninguna credencial de GitHub.
# El .env del VPS no se toca: lo crea una vez generar_env.sh en la propia máquina.
set -euo pipefail

DESTINO="${1:-}"
[[ -n "$DESTINO" ]] || { echo "Uso: $0 <destino-ssh>" >&2; exit 1; }
SERVIDOR="$(cd "$(dirname "$0")/.." && pwd)"

if [[ -n "$(git -C "$SERVIDOR" status --porcelain -- .)" ]]; then
	echo "AVISO: servidor/ tiene cambios sin commitear; se despliegan tal cual." >&2
fi
VERSION="$(git -C "$SERVIDOR" rev-parse --short HEAD)"

# Sin cambiar permisos: Grafana (usuario 472 en su contenedor) tiene que poder leer sus ficheros.
# --include va primero porque gana la primera regla que coincide; lo excluido no se borra.
rsync -rlt --delete --include='.env.ejemplo' \
	--exclude='.env' --exclude='.env.*' --exclude='tests/' --exclude='.venv/' \
	--exclude='__pycache__/' --exclude='.pytest_cache/' --exclude='.ruff_cache/' \
	--exclude='raiz.crt' --exclude='compose.desarrollo.yml' --exclude='VERSION' \
	"$SERVIDOR/" "$DESTINO:plataforma/"
echo "$VERSION" | ssh "$DESTINO" 'cat > plataforma/VERSION'

ssh "$DESTINO" 'cd plataforma && test -f .env || { echo "Falta .env: bash despliegue/generar_env.sh <dominio>" >&2; exit 1; }
	docker compose --env-file .env up -d --build --wait --remove-orphans && docker image prune -f >/dev/null
	docker compose --env-file .env ps --format "table {{.Service}}\t{{.Status}}"'
echo "Desplegada la versión $VERSION. Comprobar: python3 servidor/comprobar_despliegue.py https://<dominio> --limites"
