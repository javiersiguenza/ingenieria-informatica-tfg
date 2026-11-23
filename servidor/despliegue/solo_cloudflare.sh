#!/usr/bin/env bash
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
#
# Solo las redes de Cloudflare llegan a los puertos 80 y 443 (S06). Instalado en /usr/local/sbin y
# lanzado por solo-cloudflare.service al arrancar y cada vez que se reinicia Docker:
#
#   sudo solo_cloudflare.sh            cierra el acceso directo
#   sudo solo_cloudflare.sh abrir      lo vuelve a abrir (p. ej. para quitar el proxy)
#
# Docker publica los puertos por delante de ufw, así que el filtro va en su cadena DOCKER-USER.
# Además se quitan de ufw el 80 y el 443, que solo servirían para llegar al proxy de Docker.
# El SSH no se toca. Las redes son las mismas que las del Caddyfile (lo comprueba una prueba):
# si Cloudflare añade alguna (https://www.cloudflare.com/ips/) hay que cambiarlas en los dos sitios.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Ejecutar con sudo." >&2; exit 1; }

REDES4="173.245.48.0/20 103.21.244.0/22 103.22.200.0/22 103.31.4.0/22 141.101.64.0/18 108.162.192.0/18 190.93.240.0/20 188.114.96.0/20 197.234.240.0/22 198.41.128.0/17 162.158.0.0/15 104.16.0.0/13 104.24.0.0/14 172.64.0.0/13 131.0.72.0/22"
REDES6="2400:cb00::/32 2606:4700::/32 2803:f800::/32 2405:b500::/32 2405:8100::/32 2a06:98c0::/29 2c0f:f248::/32"
IFAZ="$(ip -o route get 1.1.1.1 | sed -n 's/.* dev \([^ ]*\).*/\1/p')"
[[ -n "$IFAZ" ]] || { echo "Sin interfaz de salida." >&2; exit 1; }

aplicar() {   # $1 = iptables|ip6tables, $2 = redes
	local t="$1 -w 10" puerto
	local salto
	$t -S DOCKER-USER >/dev/null
	# Primero se quita el salto, se rehace la cadena y se vuelve a poner.
	for puerto in 80 443; do
		salto="-i $IFAZ -p tcp -m conntrack --ctorigdstport $puerto --ctdir ORIGINAL -j SOLO-CLOUDFLARE"
		while $t -C DOCKER-USER $salto 2>/dev/null; do $t -D DOCKER-USER $salto; done
	done
	$t -N SOLO-CLOUDFLARE 2>/dev/null || $t -F SOLO-CLOUDFLARE
	[[ "$2" != abrir ]] || { $t -X SOLO-CLOUDFLARE; return; }
	for red in $2; do $t -A SOLO-CLOUDFLARE -s "$red" -j RETURN; done
	$t -A SOLO-CLOUDFLARE -j DROP
	for puerto in 80 443; do
		salto="-i $IFAZ -p tcp -m conntrack --ctorigdstport $puerto --ctdir ORIGINAL -j SOLO-CLOUDFLARE"
		$t -I DOCKER-USER $salto
	done
}

if [[ "${1:-}" == abrir ]]; then
	aplicar iptables abrir; aplicar ip6tables abrir
	ufw allow 80/tcp >/dev/null; ufw allow 443/tcp >/dev/null
	echo "Acceso directo abierto (hasta el próximo arranque, salvo: systemctl disable solo-cloudflare)."
else
	aplicar iptables "$REDES4"; aplicar ip6tables "$REDES6"
	for puerto in 80 443; do ufw --force delete allow "$puerto/tcp" >/dev/null 2>&1 || true; done
	echo "80 y 443 solo desde Cloudflare."
fi
