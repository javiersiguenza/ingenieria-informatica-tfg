# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""D02 — Copia el detector elegido y genera un diccionario provisional dentro de la app.

Deja en app/BuscaObjetos/Generado/ (no se versiona):
  DetectorYOLOE26L.mlpackage  la variante elegida de modelos/coreml/ (Xcode la compila al construir)
  consultas.json              diccionario en el formato de DiccionarioDeConsultas

El diccionario es PROVISIONAL: los 17 objetos de la prueba de concepto con vectores de YOLOE-26 L
(MobileCLIP2-B + RepRTA, media de formulaciones) y un umbral común. Lo sustituyen D03 (≥ 100
objetos con sinónimos) y D04 (umbral calibrado por objeto). Los vectores salen de pesos con
licencia apple-amlr (solo investigación), por eso tampoco se versionan.

Uso: poc/.venv/bin/python modelos/preparar_app.py [--variante pal8] [--umbral 0.25]
"""

from __future__ import annotations

import argparse
import importlib.util
import json
import shutil
import sys
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(RAIZ / "benchmark"))
from precision_coco_lvis import cargar_modelo  # noqa: E402

DESTINO = RAIZ / "app" / "BuscaObjetos" / "Generado"


def diccionario_poc():
    ruta = RAIZ / "poc" / "scripts" / "05_vectores_consultas.py"
    spec = importlib.util.spec_from_file_location("vectores_consultas", ruta)
    modulo = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(modulo)
    return modulo.DICCIONARIO


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--variante", default="pal8")
    parser.add_argument("--umbral", type=float, default=0.25)
    args = parser.parse_args()
    DESTINO.mkdir(parents=True, exist_ok=True)

    origen = Path(__file__).resolve().parent / "coreml" / f"yoloe-26l-{args.variante}.mlpackage"
    modelo_app = DESTINO / "DetectorYOLOE26L.mlpackage"
    if modelo_app.exists():
        shutil.rmtree(modelo_app)
    shutil.copytree(origen, modelo_app)

    _, vector = cargar_modelo("yoloe-26l")
    entradas = []
    for es, formulaciones, (minimo, maximo) in diccionario_poc():
        v = vector(formulaciones).flatten().tolist()
        entradas.append({"es": [es], "en": formulaciones[0], "vector": [round(x, 6) for x in v],
                         "umbral": args.umbral, "tamano": [minimo, maximo]})
    (DESTINO / "consultas.json").write_text(json.dumps(entradas, ensure_ascii=False))
    (DESTINO / "LEEME.txt").write_text(
        f"Generado por modelos/preparar_app.py (variante {args.variante}, umbral {args.umbral}). No se versiona.\n")
    print(f"{modelo_app.name} ({args.variante}) + consultas.json ({len(entradas)} objetos) -> {DESTINO}")


if __name__ == "__main__":
    main()
