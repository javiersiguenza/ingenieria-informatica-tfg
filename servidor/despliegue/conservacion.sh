#!/usr/bin/env bash
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
#
# Conservación de los registros con IP (S09): 30 días como máximo (apartado 4.1.5). Instalado en
# /usr/local/sbin y lanzado cada día por plataforma-conservacion.timer:
#
#   sudo conservacion.sh             borra lo caducado y comprueba los plazos
#   sudo conservacion.sh comprobar   solo comprueba
#
# En el VPS todo registro con IP de clientes está en journald: accesos de Caddy y Grafana (por el
# driver de Docker), sshd y cortafuegos. Se cierra el fichero en curso y se borran los que empiezan
# hace más de 28 días: con un fichero por día nada llega a los 30. Termina con error (visible en
# systemctl --failed) si queda algo fuera de plazo o si un contenedor no registra en journald.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Ejecutar con sudo." >&2; exit 1; }
DIAS=28
MAXIMO=30
COPIAS=/var/backups/plataforma
DIAS_COPIAS=15   # 14 de copia_seguridad.sh más el día en curso
FALLOS=0
fallo() { echo "FUERA DE PLAZO: $*" >&2; FALLOS=1; }

if [[ "${1:-}" != comprobar ]]; then
	journalctl --rotate
	journalctl --vacuum-time="${DIAS}d"
fi

# Primera línea guardada. Sin «| head»: con pipefail, el corte de la tubería sería un error.
PRIMERA="$(journalctl --no-pager --quiet --output=short-unix --lines=+1 | cut -d. -f1)"
[[ "$PRIMERA" =~ ^[0-9]+$ ]] || { echo "No se puede leer el registro." >&2; exit 1; }
EDAD=$((($(date +%s) - PRIMERA) / 86400))
echo "Registro más antiguo: $(date -d "@$PRIMERA" '+%F %T') ($EDAD días; máximo $MAXIMO)."
((EDAD < MAXIMO)) || fallo "registros de $EDAD días"

for c in $(docker ps --quiet --all --filter label=com.docker.compose.project=tfg-plataforma); do
	driver="$(docker inspect --format '{{.HostConfig.LogConfig.Type}}' "$c")"
	[[ "$driver" == journald ]] || fallo "el contenedor $c registra en $driver y no caduca"
done

# Las copias tienen emails. Si la copia nocturna falla no borra las antiguas: aquí se detecta.
VIEJAS="$(find "$COPIAS" -maxdepth 1 -name 'plataforma-*.dump' -type f -mtime "+$DIAS_COPIAS")"
[[ -z "$VIEJAS" ]] || fallo "copias de seguridad antiguas: $VIEJAS"
((FALLOS == 0)) && echo "Conservación correcta."
exit "$FALLOS"
