#!/usr/bin/env bash
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
#
# Prepara en el VPS lo que usa la página Operaciones del panel de administración (A07). Una vez,
# y antes de desplegar la versión que la trae (Docker crearía las carpetas como root):
#
#   sudo bash despliegue/instalar_operaciones.sh
#
# - /var/lib/plataforma/estado: historial de copias y de despliegues. Lo escriben
#   copia_seguridad.sh y recibir_despliegue.sh; el panel lo monta en solo lectura.
# - /var/lib/plataforma/peticiones: el panel deja aquí el fichero «copia» para pedir una copia.
#   Es lo único de la máquina en lo que el panel puede escribir.
# - Unidades de systemd que atienden esa petición, y la copia nocturna con su origen anotado.
# - recibir_despliegue.sh reinstalado en /usr/local/bin (apunta cada despliegue).
set -euo pipefail
[[ $EUID -eq 0 && -n "${SUDO_USER:-}" ]] || { echo "Ejecutar con sudo desde el usuario normal." >&2; exit 1; }
AQUI="$(cd "$(dirname "$0")" && pwd)"
GRUPO="$(id -gn "$SUDO_USER")"

install -d -o root -g root -m 755 /var/lib/plataforma
install -d -o "$SUDO_USER" -g "$GRUPO" -m 755 /var/lib/plataforma/estado
install -d -o "$SUDO_USER" -g "$GRUPO" -m 700 /var/lib/plataforma/peticiones

install -o root -g root -m 755 "$AQUI/recibir_despliegue.sh" /usr/local/bin/recibir_despliegue.sh
for unidad in plataforma-copia.service plataforma-copia-pedida.service; do
	sed "s/@USUARIO@/$SUDO_USER/g" "$AQUI/$unidad" >"/etc/systemd/system/$unidad"
done
install -m 0644 "$AQUI/plataforma-copia-pedida.path" /etc/systemd/system/plataforma-copia-pedida.path
systemctl daemon-reload
systemctl enable --now plataforma-copia-pedida.path
systemctl --no-pager status plataforma-copia-pedida.path | head -n 4
ls -ld /var/lib/plataforma/estado /var/lib/plataforma/peticiones
