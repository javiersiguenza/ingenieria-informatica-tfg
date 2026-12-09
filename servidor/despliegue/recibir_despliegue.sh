#!/usr/bin/env bash
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
#
# Recibe una versión de servidor/ (tar.gz por la entrada estándar) y la pone en marcha (S06).
# Instalado en /usr/local/bin del VPS, propiedad de root. Es lo único que puede ejecutar la clave
# de GitHub Actions (command= y restrict en authorized_keys); la orden que llega por SSH solo
# se usa como identificador de la versión. A mano se llama con ese identificador como argumento.
# Copia la base de datos antes y, si la versión nueva no arranca, vuelve a los ficheros de la
# anterior. Las migraciones no se deshacen solas: para eso está la copia (restaurar_copia.sh).
# Cada despliegue deja una línea en despliegues.jsonl (versión, horas y resultado: ok, revertido
# o fallo), que el panel de administración muestra (A07).
set -euo pipefail

VERSION="${1:-${SSH_ORIGINAL_COMMAND:-}}"
[[ "$VERSION" =~ ^[0-9a-f]{40}$ ]] || { echo "Versión no válida." >&2; exit 1; }
PLATAFORMA="$HOME/plataforma"
MAXIMO=$((20 * 1024 * 1024))

exec 9>"$HOME/.despliegue.lock"
flock -n 9 || { echo "Ya hay un despliegue en marcha." >&2; exit 1; }

ESTADO="${ESTADO_PLATAFORMA:-/var/lib/plataforma/estado}"
EMPEZO="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
ANTERIOR="$(cat "$PLATAFORMA/VERSION" 2>/dev/null || true)"
[[ "$ANTERIOR" =~ ^[0-9a-f]{40}$ ]] || ANTERIOR=""
RESULTADO=""   # vacío: aún no ha empezado a cambiar nada y no se apunta
anotar() {
	[[ -n "$RESULTADO" && -d "$ESTADO" && -w "$ESTADO" ]] || return 0
	printf '{"version":"%s","anterior":"%s","inicio":"%s","fin":"%s","resultado":"%s"}\n' \
		"$VERSION" "$ANTERIOR" "$EMPEZO" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$RESULTADO" \
		>>"$ESTADO/despliegues.jsonl"
	tail -n 200 "$ESTADO/despliegues.jsonl" >"$ESTADO/despliegues.jsonl.nuevo" \
		&& mv "$ESTADO/despliegues.jsonl.nuevo" "$ESTADO/despliegues.jsonl"
	chmod 644 "$ESTADO/despliegues.jsonl"
}

TRABAJO="$(mktemp -d)"
trap 'rm -rf "$TRABAJO"; anotar' EXIT
mkdir "$TRABAJO/nueva" "$TRABAJO/anterior"
head -c $((MAXIMO + 1)) >"$TRABAJO/version.tgz"
[[ $(stat -c %s "$TRABAJO/version.tgz") -le $MAXIMO ]] || { echo "Paquete demasiado grande." >&2; exit 1; }
tar -xzf "$TRABAJO/version.tgz" -C "$TRABAJO/nueva" --no-same-owner
[[ -f "$TRABAJO/nueva/compose.yml" ]] || { echo "El paquete no es servidor/." >&2; exit 1; }
[[ -f "$PLATAFORMA/.env" ]] || { echo "Falta $PLATAFORMA/.env (generar_env.sh)." >&2; exit 1; }

sincronizar() { rsync -rlt --checksum --delete --exclude='/.env' --exclude='/VERSION' "$1/" "$PLATAFORMA/"; }
compose() { (cd "$PLATAFORMA" && docker compose --env-file .env "$@"); }
# Caddy y Grafana leen su configuración al arrancar, y un fichero montado sigue apuntando al
# antiguo aunque se sustituya: hay que reiniciarlos para que lean el nuevo.
# Un servicio sin comprobación de salud que se cae al arrancar pasa la espera de Compose (Docker lo
# reinicia sin parar): se mira durante medio minuto que ninguno esté reiniciándose.
estable() {
	local i reiniciando
	for i in 1 2 3 4 5 6; do
		sleep 5
		reiniciando="$(compose ps --status restarting --format '{{.Service}}')"
		if [[ -n "$reiniciando" ]]; then
			echo "No se mantiene en marcha: $reiniciando" >&2
			return 1
		fi
	done
}
arrancar() {
	compose up -d --build --wait --wait-timeout 180 --remove-orphans \
		&& compose restart caddy grafana && compose up -d --wait --wait-timeout 120 && estable
}

RESULTADO=fallo
if [[ -n "$(compose ps --status running -q postgres 2>/dev/null)" ]]; then
	ORIGEN_COPIA=despliegue bash "$PLATAFORMA/despliegue/copia_seguridad.sh" "$PLATAFORMA" /var/backups/plataforma
fi
rsync -rlt --exclude='/.env' --exclude='/VERSION' "$PLATAFORMA/" "$TRABAJO/anterior/"
sincronizar "$TRABAJO/nueva"
if ! arrancar; then
	echo "La versión $VERSION no arranca." >&2
	if [[ -f "$PLATAFORMA/VERSION" ]]; then
		echo "Se vuelve a la $(cat "$PLATAFORMA/VERSION")." >&2
		sincronizar "$TRABAJO/anterior"
		if arrancar; then RESULTADO=revertido; else echo "La versión anterior tampoco arranca: revisar a mano." >&2; fi
	fi
	exit 1
fi
echo "$VERSION" >"$PLATAFORMA/VERSION"
RESULTADO=ok
docker image prune -f >/dev/null
compose ps --format 'table {{.Service}}\t{{.Status}}'
echo "Desplegada la versión $VERSION."
