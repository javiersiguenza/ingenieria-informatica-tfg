# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Prueba 4: tiempos de inferencia de los modelos Core ML en el Mac (referencia, no sustituye al iPhone).

Proyecto desarrollado como parte del Trabajo de Fin de Estudios del
Grado en Ingeniería Informática de UNIR.
"""

import json
import statistics
import time
from pathlib import Path

import clip
import coremltools as ct
import numpy as np
from PIL import Image

POC_DIR = Path(__file__).resolve().parent.parent
MODELS_DIR = POC_DIR / "models"
RESULTS_DIR = POC_DIR / "results"
REPETICIONES = 50


def medir(funcion):
    funcion()
    tiempos = []
    for _ in range(REPETICIONES):
        t0 = time.perf_counter()
        funcion()
        tiempos.append((time.perf_counter() - t0) * 1000)
    tiempos.sort()
    return {"media_ms": round(statistics.mean(tiempos), 1),
            "p95_ms": round(tiempos[int(0.95 * len(tiempos)) - 1], 1)}


def main() -> None:
    t0 = time.perf_counter()
    detector = ct.models.MLModel(str(MODELS_DIR / "yolov8s-worldv2-texto.mlpackage"))
    codificador = ct.models.MLModel(str(MODELS_DIR / "clip-vitb32-texto.mlpackage"))
    carga_ms = (time.perf_counter() - t0) * 1000

    tokens = clip.tokenize(["book"]).numpy().astype(np.int32)
    emb = codificador.predict({"tokens": tokens})["embedding"].astype(np.float32).reshape(1, 1, -1)
    imagen = Image.new("RGB", (640, 640), (120, 120, 120))

    resultado = {
        "prueba": "04_benchmark_mac",
        "equipo": "MacBook Pro M5 16 GB",
        "repeticiones": REPETICIONES,
        "carga_modelos_ms": round(carga_ms, 1),
        "codificador_texto": medir(lambda: codificador.predict({"tokens": tokens})),
        "detector": medir(lambda: detector.predict({"imagen": imagen, "texto": emb})),
    }
    (RESULTS_DIR / "04_benchmark_mac.json").write_text(json.dumps(resultado, indent=2, ensure_ascii=False))
    print(json.dumps(resultado, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
