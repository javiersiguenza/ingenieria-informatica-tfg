# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""D03 — ¿Ayuda promediar sinónimos en inglés («prompt ensembling») o basta con un nombre?

El diccionario de D03 da varias formulaciones a muchos objetos («mug | cup»). Antes de generar
145 vectores con esa regla se comprueba con datos, en los 16 objetos que ya tienen estados P/p/N
en COCO/LVIS (T01), con el detector de la app (Core ML pal8) y el protocolo de T03/D02:

  poc       formulaciones de la prueba de concepto (las de T03 y D02)
  d03       todas las formulaciones de objetos.csv, promediadas
  primera   solo la primera formulación de objetos.csv

La regla se decide en la partición de CALIBRACIÓN (la de D04) y la de evaluación solo se informa,
para no ajustar el diccionario sobre las imágenes con las que se medirá el resultado (V02).

Uso: poc/.venv/bin/python modelos/diccionario/comparar_formulaciones.py [--particion calibracion]
"""

from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path

import coremltools as ct
import numpy as np

DIR = Path(__file__).resolve().parent
RAIZ = DIR.parent.parent
sys.path.insert(0, str(RAIZ / "benchmark"))
sys.path.insert(0, str(RAIZ / "modelos"))
sys.path.insert(0, str(DIR))
from precision_coco_lvis import DATOS, EXCLUIDOS, cargar_diccionario, cargar_modelo, seleccionar_imagenes  # noqa: E402
from evaluar_coreml import COREML, evaluar  # noqa: E402
import diccionario  # noqa: E402

# Nombre del objeto en T01/T03 (diccionario de la PoC) -> id de objetos.csv
EQUIVALENCIAS = {
    "gafas": "gafas", "gafas de sol": "gafas_sol", "llaves": "llaves", "mando a distancia": "mando",
    "móvil": "movil", "cartera": "cartera", "libro": "libro", "taza": "taza", "botella": "botella",
    "mochila": "mochila", "zapato": "zapato", "auriculares": "auriculares", "portátil": "portatil",
    "ratón": "raton", "silla": "silla", "cojín": "cojin",
}
SALIDA = RAIZ / "modelos" / "resultados" / "formulaciones.json"


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--particion", default="calibracion", choices=["calibracion", "evaluacion"])
    parser.add_argument("--variante", default="pal8")
    parser.add_argument("--max-negativos", type=int, default=600)
    parser.add_argument("--limite", type=int, default=None)
    args = parser.parse_args()

    poc = cargar_diccionario()
    d03 = {o.id: o for o in diccionario.cargar()}
    objetos = [o for o in poc if o not in EXCLUIDOS]
    configuraciones = {
        "poc": {o: poc[o] for o in objetos},
        "d03": {o: d03[EQUIVALENCIAS[o]].en for o in objetos},
        "primera": {o: d03[EQUIVALENCIAS[o]].en[:1] for o in objetos},
    }

    datos = json.loads((DATOS / "anotaciones" / f"{args.particion}.json").read_text())
    seleccion = {o: seleccionar_imagenes(datos["imagenes"], o, args.max_negativos, args.limite) for o in objetos}
    _, vector = cargar_modelo("yoloe-26l")
    modelo = ct.models.MLModel(str(COREML / f"yoloe-26l-{args.variante}.mlpackage"), compute_units=ct.ComputeUnit.ALL)

    resultados = json.loads(SALIDA.read_text()) if SALIDA.exists() and not args.limite else {}
    clave = args.particion + ("" if not args.limite else "_prueba")
    resultados[clave] = {}
    cache: dict[tuple[str, tuple[str, ...]], dict] = {}
    for nombre, formulaciones in configuraciones.items():
        t0 = time.time()
        por_objeto = {}
        for o in objetos:
            k = (o, tuple(formulaciones[o]))
            if k not in cache:  # misma formulación en dos configuraciones: no se repite la pasada
                v = vector(formulaciones[o]).numpy().astype(np.float32)
                cache[k] = evaluar(modelo, seleccion[o], o, v) | {"formulaciones": formulaciones[o]}
            por_objeto[o] = cache[k]
            print(f"{nombre:8s} {o:18s} {formulaciones[o]} AP50 {por_objeto[o]['AP50']:.3f}", flush=True)
        resultados[clave][nombre] = {
            "mAP50": round(float(np.mean([m["AP50"] for m in por_objeto.values()])), 4),
            "mAP50_95": round(float(np.mean([m["AP50_95"] for m in por_objeto.values()])), 4),
            "objetos": por_objeto,
        }
        print(f"== {clave} {nombre}: mAP50 {resultados[clave][nombre]['mAP50']:.3f} ({time.time() - t0:.0f} s)", flush=True)
    SALIDA.write_text(json.dumps(resultados, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
