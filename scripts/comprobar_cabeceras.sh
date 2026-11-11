#!/usr/bin/env bash
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
#
# Comprueba que todos los ficheros fuente versionados llevan la cabecera del TFG (mención a UNIR y
# SPDX-License-Identifier: AGPL-3.0-only) en sus 10 primeras líneas. Se usará en la integración
# continua (S07). Uso: scripts/comprobar_cabeceras.sh   (sale con 1 si falta alguna)
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
faltan=0
while IFS= read -r f; do
    cabecera=$(head -n 10 "$f")
    if ! grep -q "SPDX-License-Identifier: AGPL-3.0-only" <<<"$cabecera" || ! grep -q "UNIR" <<<"$cabecera"; then
        echo "Sin cabecera: $f"
        faltan=$((faltan + 1))
    fi
done < <(git ls-files -co --exclude-standard -- '*.swift' '*.py' '*.sh' '*project.yml')
if [ "$faltan" -gt 0 ]; then
    echo "$faltan fichero(s) sin cabecera del TFG"
    exit 1
fi
echo "Cabeceras correctas en todos los fuentes"
