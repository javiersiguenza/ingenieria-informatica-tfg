# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""D02 — Exporta el detector de la app (YOLOE-26 L) a Core ML y genera las variantes comprimidas.

Parte del mismo grafo que T03 (benchmark/exportar_coreml.py): entradas «imagen» (640x640 RGB) y
«texto» (1x1x512, vector tras RepRTA ya normalizado), salida «salida» (1, 5, 8400) = cx, cy, w, h,
puntuación por ancla, sin NMS. Variantes (compresión solo de pesos, sin datos de calibración):

  fp16   referencia (la de T03)
  pal8   paletización k-means a 8 bits por tensor
  lin8   cuantización lineal simétrica a int8 por canal
  pal6   paletización k-means a 6 bits por tensor
  pal4   paletización k-means a 4 bits por grupos de 16 canales (requiere iOS 18)

La cuantización de activaciones (W8A8) no se prueba: necesita datos de calibración y el Neural
Engine del A16 no la acelera (solo A17 Pro/M4 en adelante).

Salida: modelos/coreml/yoloe-26l-<variante>.mlpackage (no se versiona) y
modelos/resultados/exportacion.json con tamaño y comprobación frente a PyTorch.

Uso: poc/.venv/bin/python modelos/exportar_detector.py [--variantes fp16 pal8 ...]
"""

from __future__ import annotations

import argparse
import json
import shutil
import sys
import time
from pathlib import Path

import coremltools as ct
import coremltools.optimize.coreml as cto
import numpy as np
import torch

RAIZ = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(RAIZ / "benchmark"))
from exportar_coreml import preparar, puntuacion_maxima  # noqa: E402

MODELO = "yoloe-26l"
SALIDA = Path(__file__).resolve().parent / "coreml"
RESULTADOS = Path(__file__).resolve().parent / "resultados"
IMGSZ = 640

VARIANTES = {
    "fp16": None,
    "pal8": cto.OpPalettizerConfig(mode="kmeans", nbits=8, granularity="per_tensor"),
    "lin8": cto.OpLinearQuantizerConfig(mode="linear_symmetric", dtype="int8", granularity="per_channel"),
    "pal6": cto.OpPalettizerConfig(mode="kmeans", nbits=6, granularity="per_tensor"),
    "pal4": cto.OpPalettizerConfig(mode="kmeans", nbits=4, granularity="per_grouped_channel", group_size=16),
}


def convertir_fp16():
    envoltorio, texto = preparar(MODELO)
    imagen = torch.rand(1, 3, IMGSZ, IMGSZ)
    with torch.no_grad():
        envoltorio(imagen, texto)  # la cabeza calcula las anclas en la primera pasada
        traza = torch.jit.trace(envoltorio, (imagen, texto), strict=False, check_trace=False)
    modelo = ct.convert(
        traza,
        inputs=[
            ct.ImageType(name="imagen", shape=imagen.shape, scale=1 / 255.0, bias=[0, 0, 0]),
            ct.TensorType(name="texto", shape=texto.shape),
        ],
        outputs=[ct.TensorType(name="salida")],
        minimum_deployment_target=ct.target.iOS18,
        compute_precision=ct.precision.FLOAT16,
    )
    return modelo, envoltorio, texto


def comprimir(base, variante: str):
    config = VARIANTES[variante]
    if config is None:
        return base
    opt = cto.OptimizationConfig(global_config=config)
    if isinstance(config, cto.OpPalettizerConfig):
        return cto.palettize_weights(base, opt)
    return cto.linear_quantize_weights(base, opt)


def main() -> None:
    from PIL import Image
    from ultralytics.utils import ASSETS

    parser = argparse.ArgumentParser()
    parser.add_argument("--variantes", nargs="+", default=list(VARIANTES))
    args = parser.parse_args()
    SALIDA.mkdir(exist_ok=True)
    RESULTADOS.mkdir(exist_ok=True)

    base, envoltorio, texto = convertir_fp16()
    img = Image.open(ASSETS / "bus.jpg").convert("RGB").resize((IMGSZ, IMGSZ))
    x = torch.from_numpy(np.asarray(img).copy()).permute(2, 0, 1)[None].float() / 255.0
    with torch.no_grad():
        ref = envoltorio(x, texto)
    ref = (ref[0] if isinstance(ref, (tuple, list)) else ref).numpy()

    ruta_json = RESULTADOS / "exportacion.json"
    resultados = json.loads(ruta_json.read_text()) if ruta_json.exists() else {}
    for variante in args.variantes:
        t0 = time.time()
        modelo = comprimir(base, variante)
        modelo.short_description = (f"{MODELO} ({variante}) con vector de texto como entrada — "
                                    "TFG Grado en Ingeniería Informática (UNIR)")
        modelo.author = "Javier Sigüenza (TFG UNIR) a partir de YOLOE-26 (Ultralytics, AGPL-3.0)"
        modelo.license = "AGPL-3.0"
        ruta = SALIDA / f"{MODELO}-{variante}.mlpackage"
        if ruta.exists():
            shutil.rmtree(ruta)
        modelo.save(str(ruta))
        out = ct.models.MLModel(str(ruta)).predict(
            {"imagen": img, "texto": texto.numpy().astype(np.float32)})["salida"]
        resultados[variante] = {
            "fichero": ruta.name,
            "tamano_mb": round(sum(f.stat().st_size for f in ruta.rglob("*") if f.is_file()) / 1e6, 1),
            "bus_pytorch": round(puntuacion_maxima(ref), 4),
            "bus_coreml": round(puntuacion_maxima(out), 4),
            "error_medio_puntuacion": round(float(np.abs(np.asarray(out)[0, 4] - ref[0, 4]).mean()), 5),
            "segundos": round(time.time() - t0, 1),
        }
        print(variante, json.dumps(resultados[variante], ensure_ascii=False), flush=True)
        ruta_json.write_text(json.dumps(resultados, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
