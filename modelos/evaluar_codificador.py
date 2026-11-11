# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""D05 — ¿Detecta igual el detector con los vectores del codificador Core ML que con los de PyTorch?

El coseno ≥ 0,98 (exportar_codificador.py) es el criterio de RF-02, pero en D02 una comprobación
indirecta no detectó la caída de lin8. Aquí se mide lo que importa: el mAP50 del detector de la app
(Core ML pal8) en los 16 objetos con estados en COCO/LVIS (protocolo de T03, partición de evaluación)
con el vector de cada objeto calculado de dos formas:

  pytorch      get_text_pe de Ultralytics en FP32 (lo que hay en consultas.json)
  <variante>   codificador Core ML (tokens de CLIP → MobileCLIP2-B + RepRTA), con varias
               formulaciones promediadas y normalizadas igual que en el diccionario

Salida: modelos/resultados/codificador_deteccion.json.

Uso: poc/.venv/bin/python modelos/evaluar_codificador.py [--variantes pal8] [--limite 50]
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
RAIZ = DIR.parent
sys.path.insert(0, str(RAIZ / "benchmark"))
sys.path.insert(0, str(DIR))
sys.path.insert(0, str(DIR / "diccionario"))
from precision_coco_lvis import DATOS, seleccionar_imagenes  # noqa: E402
from evaluar_coreml import COREML, evaluar  # noqa: E402
from exportar_codificador import referencia, tokenizar  # noqa: E402
from comparar_formulaciones import EQUIVALENCIAS  # noqa: E402
import diccionario  # noqa: E402

SALIDA = DIR / "resultados" / "codificador_deteccion.json"


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--variantes", nargs="+", default=["pal8"])
    parser.add_argument("--detector", default="pal8")
    parser.add_argument("--max-negativos", type=int, default=600)
    parser.add_argument("--limite", type=int, default=None)
    args = parser.parse_args()

    d03 = {o.id: o for o in diccionario.cargar()}
    objetos = {nombre: d03[i].en for nombre, i in EQUIVALENCIAS.items()}
    datos = json.loads((DATOS / "anotaciones" / "evaluacion.json").read_text())
    seleccion = {o: seleccionar_imagenes(datos["imagenes"], o, args.max_negativos, args.limite) for o in objetos}
    detector = ct.models.MLModel(str(COREML / f"yoloe-26l-{args.detector}.mlpackage"), compute_units=ct.ComputeUnit.ALL)
    red, vector_ref = referencia()

    def media(v: np.ndarray) -> np.ndarray:
        m = v.mean(0)
        return (m / np.linalg.norm(m)).astype(np.float32).reshape(1, 1, -1)

    vectores = {"pytorch": {o: media(vector_ref(en)) for o, en in objetos.items()}}
    for variante in args.variantes:
        cod = ct.models.MLModel(str(COREML / f"codificador-{variante}.mlpackage"), compute_units=ct.ComputeUnit.ALL)
        vectores[variante] = {o: media(np.concatenate([cod.predict({"tokens": t[None]})["vector"]
                                                       for t in tokenizar(red, en)]))
                              for o, en in objetos.items()}

    resultados = {"detector": args.detector, "particion": "evaluacion", "configuraciones": {}}
    for nombre, vs in vectores.items():
        t0 = time.time()
        por_objeto = {}
        for o in objetos:
            coseno = float(np.dot(vs[o].ravel(), vectores["pytorch"][o].ravel()))
            por_objeto[o] = evaluar(detector, seleccion[o], o, vs[o]) | {"coseno_con_pytorch": round(coseno, 5)}
            print(f"{nombre:8s} {o:18s} AP50 {por_objeto[o]['AP50']:.3f}  coseno {coseno:.5f}", flush=True)
        resultados["configuraciones"][nombre] = {
            "mAP50": round(float(np.mean([m["AP50"] for m in por_objeto.values()])), 4),
            "mAP50_95": round(float(np.mean([m["AP50_95"] for m in por_objeto.values()])), 4),
            "objetos": por_objeto,
        }
        print(f"== {nombre}: mAP50 {resultados['configuraciones'][nombre]['mAP50']:.3f} ({time.time() - t0:.0f} s)", flush=True)
    if not args.limite:
        SALIDA.write_text(json.dumps(resultados, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
