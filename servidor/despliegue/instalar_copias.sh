#!/usr/bin/env bash
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
#
# Instala el temporizador de la copia nocturna (S06). En el VPS, desde la carpeta de la plataforma:
#
#   sudo bash despliegue/instalar_copias.sh
set -euo pipefail
[[ $EUID -eq 0 && -n "${SUDO_USER:-}" ]] || { echo "Ejecutar con sudo desde el usuario normal." >&2; exit 1; }
AQUI="$(cd "$(dirname "$0")" && pwd)"
sed "s/@USUARIO@/$SUDO_USER/g" "$AQUI/plataforma-copia.service" >/etc/systemd/system/plataforma-copia.service
install -m 0644 "$AQUI/plataforma-copia.timer" /etc/systemd/system/plataforma-copia.timer
systemctl daemon-reload
systemctl enable --now plataforma-copia.timer
systemctl start plataforma-copia.service   # una copia ahora, para comprobar que funciona
journalctl -u plataforma-copia.service -n 5 --no-pager
systemctl list-timers plataforma-copia.timer --no-pager
