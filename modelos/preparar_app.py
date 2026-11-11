# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""D02 — Copia el detector elegido dentro de la app.

Deja en app/BuscaObjetos/Generado/ (no se versiona) DetectorYOLOE26L.mlpackage, la variante
elegida de modelos/coreml/ (Xcode la compila al construir). El diccionario (consultas.json) lo
genera aparte modelos/diccionario/generar_diccionario.py (D03).

Uso: poc/.venv/bin/python modelos/preparar_app.py [--variante pal8]
"""

from __future__ import annotations

import argparse
import shutil
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
DESTINO = RAIZ / "app" / "BuscaObjetos" / "Generado"


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--variante", default="pal8")
    args = parser.parse_args()
    DESTINO.mkdir(parents=True, exist_ok=True)

    origen = Path(__file__).resolve().parent / "coreml" / f"yoloe-26l-{args.variante}.mlpackage"
    modelo_app = DESTINO / "DetectorYOLOE26L.mlpackage"
    if modelo_app.exists():
        shutil.rmtree(modelo_app)
    shutil.copytree(origen, modelo_app)

    (DESTINO / "LEEME.txt").write_text(
        f"Generado por modelos/preparar_app.py (detector {args.variante}) y "
        "modelos/diccionario/generar_diccionario.py (consultas.json). No se versiona.\n")
    print(f"{modelo_app.name} ({args.variante}) -> {DESTINO}")


if __name__ == "__main__":
    main()
