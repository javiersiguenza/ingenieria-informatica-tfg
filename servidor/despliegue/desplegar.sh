#!/usr/bin/env bash
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
#
# Despliega a mano el último commit local en el VPS (S06). Lo normal es que lo haga GitHub Actions
# al subir a main (.github/workflows/servidor.yml); esto queda como alternativa:
#
#   bash servidor/despliegue/desplegar.sh <destino-ssh>       (p. ej. tfg-vps, de ~/.ssh/config)
#
# git archive solo empaqueta lo versionado: nunca viajan .env ni cachés.
set -euo pipefail
DESTINO="${1:-}"
[[ -n "$DESTINO" ]] || { echo "Uso: $0 <destino-ssh>" >&2; exit 1; }
RAIZ="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
VERSION="$(git -C "$RAIZ" rev-parse HEAD)"
[[ -z "$(git -C "$RAIZ" status --porcelain -- servidor)" ]] || echo "AVISO: los cambios sin commitear no se despliegan." >&2
git -C "$RAIZ" archive --format=tar.gz "HEAD:servidor" | ssh "$DESTINO" "recibir_despliegue.sh $VERSION"
