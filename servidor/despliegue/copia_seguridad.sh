#!/usr/bin/env bash
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
#
# Copia de seguridad de la base de datos de la plataforma (S06). En el VPS la lanza cada noche
# el temporizador plataforma-copia.timer; también se puede ejecutar a mano:
#
#   bash despliegue/copia_seguridad.sh [carpeta-de-la-plataforma] [carpeta-de-las-copias]
#
# Volcado lógico de PostgreSQL (pg_dump, formato custom, comprimido) hecho con el propietario de
# la base de datos dentro del contenedor: es coherente aunque la API esté escribiendo y se
# restaura en cualquier PostgreSQL ≥ 18. No copia Grafana (sus paneles y su fuente de datos se
# generan desde el repositorio) ni los certificados de Caddy (se vuelven a pedir).
# Conserva DIAS_COPIAS días (14 por defecto). Las copias tienen datos personales (emails de las
# cuentas): permisos 600 y su caducidad forma parte de la conservación de datos (apartado 4.1.5).
#
# Cada copia se restaura además en una base de datos de usar y tirar (comprobacion_copia) para
# saber que sirve, y el resultado se apunta en una línea de copias.jsonl, que el panel de
# administración lee (A07). Si esa restauración de prueba falla, la copia se conserva y la línea
# lo dice: una copia dudosa vale más que ninguna.
set -euo pipefail

PLATAFORMA="${1:-$HOME/plataforma}"
COPIAS="${2:-/var/backups/plataforma}"
DIAS="${DIAS_COPIAS:-14}"
ESTADO="${ESTADO_PLATAFORMA:-/var/lib/plataforma/estado}"
# Quién la pide: nocturna, panel, despliegue o manual.
ORIGEN="${ORIGEN_COPIA:-manual}"
[[ "$ORIGEN" =~ ^[a-z]{1,12}$ ]] || ORIGEN=manual
INICIO="$(date +%s)"

cd "$PLATAFORMA"
umask 077
mkdir -p "$COPIAS"
FICHERO="$COPIAS/plataforma-$(date +%Y%m%d-%H%M%S).dump"
PARCIAL="$FICHERO.parcial"

# anotar <resultado> <fichero> <bytes> <restauracion> <tablas>
anotar() {
	[[ -d "$ESTADO" && -w "$ESTADO" ]] || return 0
	printf '{"fecha":"%s","origen":"%s","resultado":"%s","fichero":"%s","bytes":%d,"segundos":%d,"restauracion":"%s","tablas":%d}\n' \
		"$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$ORIGEN" "$1" "$2" "$3" "$(($(date +%s) - INICIO))" "$4" "$5" \
		>>"$ESTADO/copias.jsonl"
	tail -n 200 "$ESTADO/copias.jsonl" >"$ESTADO/copias.jsonl.nuevo" && mv "$ESTADO/copias.jsonl.nuevo" "$ESTADO/copias.jsonl"
	chmod 644 "$ESTADO/copias.jsonl"
}
HECHA=0
al_salir() {
	rm -f "$PARCIAL"
	[[ $HECHA -eq 1 ]] || anotar fallo "" 0 omitida 0
}
trap al_salir EXIT

# Las variables POSTGRES_* ya están en el entorno del contenedor: el .env no se lee aquí.
docker compose --env-file .env exec -T postgres \
	sh -c 'pg_dump --format=custom --compress=6 --username="$POSTGRES_USER" --dbname="$POSTGRES_DB"' \
	>"$PARCIAL"

# Un volcado vacío o cortado no debe sustituir a las copias buenas: se comprueba que pg_restore
# puede leer su índice antes de darlo por bueno y de borrar las antiguas.
docker compose --env-file .env exec -T postgres pg_restore --list >/dev/null <"$PARCIAL"
mv "$PARCIAL" "$FICHERO"

# Restauración de prueba: la copia entera en una base de datos aparte, que se borra al terminar
# (también si falla). Escribe el número de tablas restauradas si coincide con el de la base de
# datos real. No toca los datos de la plataforma.
restaurar_de_prueba() {
	docker compose --env-file .env exec -T postgres sh -c '
		set -e
		B=comprobacion_copia
		trap "dropdb --if-exists --username=\"$POSTGRES_USER\" $B" EXIT
		dropdb --if-exists --username="$POSTGRES_USER" $B
		createdb --username="$POSTGRES_USER" $B
		pg_restore --no-owner --exit-on-error --username="$POSTGRES_USER" --dbname=$B >/dev/null
		contar="SELECT count(*) FROM pg_tables WHERE schemaname = current_schema()"
		restauradas="$(psql -XAtq --username="$POSTGRES_USER" --dbname=$B -c "$contar")"
		reales="$(psql -XAtq --username="$POSTGRES_USER" --dbname="$POSTGRES_DB" -c "$contar")"
		if [ "$restauradas" -gt 0 ] && [ "$restauradas" = "$reales" ]; then echo "$restauradas"; else exit 1; fi
	' <"$FICHERO"
}
RESTAURACION=fallo
TABLAS="$(restaurar_de_prueba 2>/dev/null | tail -n 1)" || TABLAS=""
if [[ "$TABLAS" =~ ^[0-9]+$ ]]; then RESTAURACION=ok; else TABLAS=0; fi

BYTES="$(wc -c <"$FICHERO" | tr -d ' ')"
HECHA=1
anotar ok "$(basename "$FICHERO")" "$BYTES" "$RESTAURACION" "$TABLAS"

find "$COPIAS" -maxdepth 1 -name 'plataforma-*.dump' -type f -mtime "+$((DIAS - 1))" -delete
echo "Copia: $FICHERO ($(du -h "$FICHERO" | cut -f1)); restauración de prueba: $RESTAURACION; se conservan $DIAS días."
