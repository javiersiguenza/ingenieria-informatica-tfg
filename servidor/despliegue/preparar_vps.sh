#!/usr/bin/env bash
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
#
# Bastionado del VPS (S06, RNF-09). Se ejecuta una vez, en el VPS recién instalado con Debian 13,
# desde el usuario que crea OVH (debian) y que ya entra con clave SSH:
#
#   sudo bash preparar_vps.sh
#
# Es idempotente: volver a ejecutarlo deja la máquina igual. Hace:
#   1. Actualiza el sistema e instala lo mínimo (cortafuegos, actualizaciones automáticas).
#   2. SSH solo con clave: sin contraseñas y sin entrar como root.
#   3. Cortafuegos: entrada cerrada salvo 22, 80 y 443/tcp (sin HTTP/3: no hace falta 443/udp).
#   4. Actualizaciones de seguridad automáticas, con reinicio a las 04:30 si hacen falta.
#   5. Docker Engine y Compose desde el repositorio oficial de Docker.
#   6. Zona horaria Europe/Madrid (fechas de las copias y de los registros).
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
	echo "Ejecutar con sudo: sudo bash $0" >&2
	exit 1
fi
USUARIO="${SUDO_USER:-}"
if [[ -z "$USUARIO" || "$USUARIO" == root ]]; then
	echo "Ejecutar con sudo desde el usuario normal (no como root): se le da acceso a Docker." >&2
	exit 1
fi
# Salvaguarda: no cerrar las contraseñas de SSH si el usuario aún no entra con clave.
CLAVES="$(getent passwd "$USUARIO" | cut -d: -f6)/.ssh/authorized_keys"
if [[ ! -s "$CLAVES" ]]; then
	echo "$USUARIO no tiene claves en $CLAVES: añadir la clave pública antes de seguir." >&2
	exit 1
fi
. /etc/os-release
if [[ "$ID" != debian ]]; then
	echo "Pensado para Debian (este sistema es $ID $VERSION_ID)." >&2
	exit 1
fi

echo "== 1. Sistema"
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get -y -q full-upgrade
apt-get -y -q install ca-certificates curl ufw unattended-upgrades apt-listchanges rsync
timedatectl set-timezone Europe/Madrid

echo "== 2. SSH solo con clave"
cat >/etc/ssh/sshd_config.d/10-tfg.conf <<'EOF'
# S06: solo claves SSH; ni contraseñas ni root.
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
PubkeyAuthentication yes
MaxAuthTries 3
LoginGraceTime 30
X11Forwarding no
AllowAgentForwarding no
EOF
# Las imágenes de algunos proveedores traen un fichero que reactiva las contraseñas; el primero
# que se lee gana, por eso el nuestro empieza por 10 y se avisa si hay otro antes.
for f in /etc/ssh/sshd_config.d/*.conf; do
	[[ "$f" < /etc/ssh/sshd_config.d/10-tfg.conf ]] && grep -qi '^ *PasswordAuthentication *yes' "$f" \
		&& echo "AVISO: $f activa las contraseñas antes que 10-tfg.conf; revisarlo." >&2
done
sshd -t  # no recargar con una configuración rota (se perdería el acceso)
systemctl reload ssh

echo "== 3. Cortafuegos"
ufw --force reset >/dev/null
ufw default deny incoming
ufw default allow outgoing
ufw limit 22/tcp comment 'SSH'
ufw allow 80/tcp comment 'HTTP: Lets Encrypt y redireccion'
ufw allow 443/tcp comment 'HTTPS: Caddy'
ufw --force enable
# Docker publica los puertos con sus propias reglas, por delante de ufw: un puerto publicado
# queda abierto aunque ufw no lo permita. compose.yml solo publica 80 y 443 (los de Caddy) y
# comprobar_despliegue.py verifica desde fuera que los internos (5432, 3000, 8000) están cerrados.

echo "== 4. Actualizaciones automáticas"
cat >/etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
EOF
cat >/etc/apt/apt.conf.d/52tfg-unattended <<'EOF'
// S06: se instalan las actualizaciones de seguridad de Debian y las de Docker.
Unattended-Upgrade::Origins-Pattern {
        "origin=Debian,codename=${distro_codename}-security,label=Debian-Security";
        "origin=Debian,codename=${distro_codename},label=Debian";
        "origin=Docker";
};
Unattended-Upgrade::Automatic-Reboot "true";
Unattended-Upgrade::Automatic-Reboot-Time "04:30";
Unattended-Upgrade::Remove-Unused-Dependencies "true";
EOF
systemctl enable --now unattended-upgrades

echo "== 5. Docker"
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian $VERSION_CODENAME stable" \
	>/etc/apt/sources.list.d/docker.list
apt-get update -q
apt-get -y -q install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
systemctl enable --now docker
# Acceso a Docker sin sudo. Ojo: pertenecer al grupo docker equivale a ser root en la máquina;
# aquí solo lo tiene el único usuario que entra, que ya es administrador con sudo.
usermod -aG docker "$USUARIO"

echo "== 6. Carpetas de la plataforma y de las copias"
install -d -o "$USUARIO" -g "$USUARIO" -m 0750 "/home/$USUARIO/plataforma"
install -d -o "$USUARIO" -g "$USUARIO" -m 0700 /var/backups/plataforma

echo
echo "Hecho. Cerrar la sesión SSH y volver a entrar (para el grupo docker)."
echo "Comprobación: ufw status verbose · docker version · sshd -T | grep -i passwordauth"
