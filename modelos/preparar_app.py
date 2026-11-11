# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""D02/D05 — Copia el detector y el codificador de texto elegidos dentro de la app.

Deja en app/BuscaObjetos/Generado/ (no se versiona) DetectorYOLOE26L.mlpackage y
CodificadorMobileCLIP2B.mlpackage, las variantes elegidas de modelos/coreml/ (Xcode las compila al
construir). El diccionario (consultas.json) lo
genera aparte modelos/diccionario/generar_diccionario.py (D03).

Uso: poc/.venv/bin/python modelos/preparar_app.py [--variante pal8] [--codificador pal8]
"""

from __future__ import annotations

import argparse
import shutil
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
DESTINO = RAIZ / "app" / "BuscaObjetos" / "Generado"


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--variante", default="pal8", help="variante del detector (D02)")
    parser.add_argument("--codificador", default="pal8", help="variante del codificador de texto (D05)")
    args = parser.parse_args()
    DESTINO.mkdir(parents=True, exist_ok=True)

    coreml = Path(__file__).resolve().parent / "coreml"
    for origen, nombre in [(coreml / f"yoloe-26l-{args.variante}.mlpackage", "DetectorYOLOE26L.mlpackage"),
                           (coreml / f"codificador-{args.codificador}.mlpackage", "CodificadorMobileCLIP2B.mlpackage")]:
        modelo_app = DESTINO / nombre
        if modelo_app.exists():
            shutil.rmtree(modelo_app)
        shutil.copytree(origen, modelo_app)
        print(f"{origen.name} -> {modelo_app.relative_to(RAIZ)}")

    (DESTINO / "LEEME.txt").write_text(
        f"Generado por modelos/preparar_app.py (detector {args.variante}, codificador {args.codificador}) y "
        "modelos/diccionario/generar_diccionario.py (consultas.json). No se versiona.\n")


if __name__ == "__main__":
    main()
