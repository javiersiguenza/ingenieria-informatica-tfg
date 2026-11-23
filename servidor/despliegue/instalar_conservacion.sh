#!/usr/bin/env bash
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
#
# Instala la caducidad de los registros (S09). En el VPS, desde la carpeta de la plataforma y con
# la versión que usa journald ya desplegada:
#
#   sudo bash despliegue/instalar_conservacion.sh
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Ejecutar con sudo." >&2; exit 1; }
AQUI="$(cd "$(dirname "$0")" && pwd)"
# Lo que ejecuta root no puede estar en una carpeta donde escribe el usuario.
install -o root -g root -m 0755 "$AQUI/conservacion.sh" /usr/local/sbin/conservacion.sh
install -d -m 0755 /etc/systemd/journald.conf.d
install -m 0644 "$AQUI/journald-conservacion.conf" /etc/systemd/journald.conf.d/10-tfg-conservacion.conf
install -m 0644 "$AQUI"/plataforma-conservacion.{service,timer} /etc/systemd/system/
systemctl restart systemd-journald
systemctl daemon-reload
systemctl enable --now plataforma-conservacion.timer
systemctl start plataforma-conservacion.service   # ahora, para comprobar que funciona
journalctl -u plataforma-conservacion.service -n 10 --no-pager
systemctl list-timers plataforma-conservacion.timer --no-pager
