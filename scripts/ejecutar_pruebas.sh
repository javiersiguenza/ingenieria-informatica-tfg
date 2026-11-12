#!/usr/bin/env bash
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
#
# Ejecuta todas las pruebas automáticas del repositorio (Q01) y resume el resultado:
#   1. Cabeceras de licencia de los fuentes.
#   2. Python: pruebas unittest de modelos/diccionario, benchmark y datos (sin modelos ni datasets).
#   3. Python: pruebas del servidor (pytest) si existen en servidor/.
#   4. Swift: paquete BuscaObjetosKit en el simulador de iOS, con cobertura por fichero.
#      Las de integración (IntegracionTests) se omiten solas si faltan los modelos o las fotos.
# Uso: scripts/ejecutar_pruebas.sh [--sin-swift] [--simulador "iPhone 17 Pro"]
# Sale con 1 si falla cualquier bloque.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)"
RAIZ=$(pwd)
PY="$RAIZ/poc/.venv/bin/python"; [ -x "$PY" ] || PY=python3
SIMULADOR="iPhone 17 Pro"; SWIFT=1
while [ $# -gt 0 ]; do
    case "$1" in
        --sin-swift) SWIFT=0 ;;
        --simulador) SIMULADOR="$2"; shift ;;
        *) echo "Opción desconocida: $1"; exit 2 ;;
    esac
    shift
done
fallos=()
SALIDA=$(mktemp -d "${TMPDIR:-/tmp}/pruebas_tfg.XXXXXX")

echo "== 1. Cabeceras"
scripts/comprobar_cabeceras.sh || fallos+=("cabeceras")

echo "== 2. Python (unittest)"
for dir in $(git ls-files -co --exclude-standard -- 'test_*.py' '*/test_*.py' | grep -v '^servidor/' | xargs -n1 dirname | sort -u); do
    echo "-- $dir"
    "$PY" -m unittest discover -s "$dir" -p 'test_*.py' > "$SALIDA/python.log" 2>&1
    estado=$?
    tail -n 3 "$SALIDA/python.log" | sed 's/^/   /'
    [ "$estado" -eq 0 ] || { fallos+=("python:$dir"); cat "$SALIDA/python.log"; }
done

echo "== 3. Servidor (pytest)"
if [ -d servidor ] && ls servidor/tests/test_*.py >/dev/null 2>&1; then
    # Entorno propio del servidor (uv, ver servidor/README.md); las pruebas usan un PostgreSQL temporal.
    if command -v uv >/dev/null; then
        (cd servidor && uv run pytest -q) || fallos+=("servidor")
    else
        (cd servidor && .venv/bin/python -m pytest -q) || fallos+=("servidor")
    fi
else
    echo "Sin pruebas del servidor todavía (llegan con S01–S03)"
fi

if [ "$SWIFT" -eq 1 ]; then
    echo "== 4. Swift (simulador: $SIMULADOR)"
    RESULTADO="$SALIDA/swift.xcresult"
    (cd app/Paquetes/BuscaObjetosKit && xcodebuild test -scheme BuscaObjetosKit \
        -destination "platform=iOS Simulator,name=$SIMULADOR" -enableCodeCoverage YES \
        -resultBundlePath "$RESULTADO" > "$SALIDA/swift.log" 2>&1)
    estado=$?
    grep -E '✘|Test run with|skipped:|error:' "$SALIDA/swift.log" | sed 's/^/   /'
    [ "$estado" -eq 0 ] || { fallos+=("swift"); echo "   Registro completo: $SALIDA/swift.log"; }
    if [ -d "$RESULTADO" ]; then
        xcrun xcresulttool get test-results summary --path "$RESULTADO" 2>/dev/null | "$PY" -c '
import json, sys
d = json.load(sys.stdin)
print("   Pruebas Swift: {} superadas, {} fallidas, {} omitidas".format(
    d["passedTests"], d["failedTests"], d["skippedTests"]))'
        xcrun xccov view --report --json "$RESULTADO" 2>/dev/null | "$PY" -c '
import json, sys
# Cada fichero aparece en varios destinos de prueba: se toma la mayor cobertura de cada uno.
mejor = {}
for t in json.load(sys.stdin)["targets"]:
    for f in t["files"]:
        if "/Sources/" not in f["path"]:
            continue
        ruta = f["path"].split("/Sources/")[-1]
        if f["coveredLines"] >= mejor.get(ruta, (-1, 0))[0]:
            mejor[ruta] = (f["coveredLines"], f["executableLines"])
if not mejor:
    sys.exit("   Sin datos de cobertura")
print("   Cobertura de líneas por fichero (Sources/):")
for ruta, (c, e) in sorted(mejor.items()):
    print(f"     {ruta:48s} {c:4d}/{e:4d}  {100 * c / max(e, 1):5.1f} %")
c = sum(v[0] for v in mejor.values()); e = sum(v[1] for v in mejor.values())
print("     {:48s} {:4d}/{:4d}  {:5.1f} %".format("TOTAL", c, e, 100 * c / max(e, 1)))'
    fi
fi

echo "=="
if [ ${#fallos[@]} -gt 0 ]; then
    echo "FALLAN: ${fallos[*]}"
    exit 1
fi
echo "Todas las pruebas superadas"
