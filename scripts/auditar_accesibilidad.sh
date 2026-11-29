#!/usr/bin/env bash
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
#
# Auditoría automática de accesibilidad de la app (D11): recorre todas las pantallas en el
# simulador, con letra normal y con la mayor de accesibilidad, y ejecuta la auditoría de Xcode en
# cada una (app/BuscaObjetosUITests). Informe: app/AUDITORIA_ACCESIBILIDAD.md.
# Requisitos: la API local en http://127.0.0.1:8000 (servidor/README.md, «Desarrollo»). El límite
# de 5 altas por hora y por IP vive en memoria: si se repite muchas veces, reiniciar la API.
# Uso: scripts/auditar_accesibilidad.sh [--simulador "iPhone 17 Pro"]
set -euo pipefail
cd "$(git rev-parse --show-toplevel)/app"
SIMULADOR="iPhone 17 Pro"
[ "${1:-}" = "--simulador" ] && SIMULADOR="$2"
curl -fsS http://127.0.0.1:8000/v1/salud >/dev/null || { echo "La API local no responde en el puerto 8000"; exit 1; }
xcodegen generate >/dev/null
# Llavero limpio: la bienvenida debe empezar sin sesión iniciada.
xcrun simctl boot "$SIMULADOR" 2>/dev/null || true
xcrun simctl keychain "$SIMULADOR" reset
SALIDA=$(mktemp -d "${TMPDIR:-/tmp}/auditoria.XXXXXX")
set +e
xcodebuild test -project BuscaObjetos.xcodeproj -scheme BuscaObjetos \
    -destination "platform=iOS Simulator,name=$SIMULADOR" -resultBundlePath "$SALIDA/auditoria.xcresult" \
    > "$SALIDA/auditoria.log" 2>&1
estado=$?
set -e
grep -E "Test Case .*(passed|failed|skipped)" "$SALIDA/auditoria.log" | sed 's/^/   /'
echo "   Incidencias (FALLO = sin aceptar):"
grep "AUDITORIA|" "$SALIDA/auditoria.log" | awk -F'|' '{print "   "$4"\t"$3"\t"$2"\t"$5}' | sort -u
echo "   Capturas y registro: $SALIDA"
exit $estado
