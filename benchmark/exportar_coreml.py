# SPDX-License-Identifier: AGPL-3.0-only
"""T03 — Exporta los detectores candidatos a Core ML con el vector de texto como entrada.

Proyecto desarrollado como parte del Trabajo de Fin de Estudios del
Grado en Ingeniería Informática de UNIR.

Mismo esquema que la prueba de concepto (poc/scripts/02_export_texto_dinamico.py), que es el que
usa la app: entradas «imagen» (640x640 RGB) y «texto» (1x1x512, vector normalizado ya
precalculado), salida «salida» sin NMS (la app la hace en Swift). En YOLOE se anula la
reparametrización RepRTA dentro del grafo: el vector de entrada es el final, tras RepRTA, como el
que calcula benchmark/precision_coco_lvis.py. FP16, iOS 17.

Comprueba además que la salida de Core ML coincide con la de PyTorch (puntuación máxima de «bus»
en la imagen de ejemplo de ultralytics) y guarda tamaño y forma de salida en
benchmark/resultados/exportacion_coreml.json.

Uso: poc/.venv/bin/python benchmark/exportar_coreml.py [--modelos yoloe-26s ...]
"""

from __future__ import annotations

import argparse
import json
import shutil
import sys
import time
from pathlib import Path

import coremltools as ct
import numpy as np
import torch
from torch import nn

sys.path.insert(0, str(Path(__file__).resolve().parent))
from precision_coco_lvis import CANDIDATOS, RESULTADOS, cargar_modelo, fijar_consulta  # noqa: E402

SALIDA_MODELOS = Path(__file__).resolve().parent / "modelos" / "coreml"
IMGSZ = 640


class DetectorConTexto(nn.Module):
    def __init__(self, red, es_world: bool):
        super().__init__()
        self.red, self.es_world = red, es_world

    def forward(self, imagen, texto):
        if self.es_world:
            return self.red.predict(imagen, txt_feats=texto)
        return self.red.predict(imagen, tpe=texto)


def preparar(nombre: str):
    from ultralytics.nn.modules import Detect

    modelo, vector = cargar_modelo(nombre)
    texto = vector(["bus"]).float()
    fijar_consulta(modelo, nombre, "bus", texto)  # una sola clase, como en la app
    red = modelo.model.float().eval().fuse()
    for m in red.modules():
        if isinstance(m, Detect):
            m.export, m.format, m.dynamic = True, "coreml", False
    if "world" not in nombre:
        cabeza = red.model[-1]
        cabeza.get_tpe = lambda t: t  # el vector de entrada ya viene tras RepRTA y normalizado
    return DetectorConTexto(red, "world" in nombre).eval(), texto


def puntuacion_maxima(salida: np.ndarray) -> float:
    """Salida (1, 5, N) [xywh + score] o, en modelos sin NMS (end-to-end), (1, N, 6) [xyxy, score, clase]."""
    salida = np.asarray(salida)
    if salida.shape[-1] == 6:
        return float(salida[0, :, 4].max())
    return float(salida[0, 4:].max())


def exportar(nombre: str) -> dict:
    from PIL import Image
    from ultralytics.utils import ASSETS

    envoltorio, texto = preparar(nombre)
    imagen = torch.rand(1, 3, IMGSZ, IMGSZ)
    with torch.no_grad():
        envoltorio(imagen, texto)  # calienta: la cabeza calcula las anclas en la primera pasada
        traza = torch.jit.trace(envoltorio, (imagen, texto), strict=False, check_trace=False)
    t0 = time.time()
    mlmodel = ct.convert(
        traza,
        inputs=[
            ct.ImageType(name="imagen", shape=imagen.shape, scale=1 / 255.0, bias=[0, 0, 0]),
            ct.TensorType(name="texto", shape=texto.shape),
        ],
        outputs=[ct.TensorType(name="salida")],
        minimum_deployment_target=ct.target.iOS17,
        compute_precision=ct.precision.FLOAT16,
    )
    mlmodel.short_description = f"{nombre} con vector de texto como entrada — TFG Grado en Ingeniería Informática (UNIR)"
    ruta = SALIDA_MODELOS / f"{nombre}.mlpackage"
    if ruta.exists():
        shutil.rmtree(ruta)
    mlmodel.save(str(ruta))
    segundos = time.time() - t0

    img = Image.open(ASSETS / "bus.jpg").convert("RGB").resize((IMGSZ, IMGSZ))
    x = torch.from_numpy(np.asarray(img).copy()).permute(2, 0, 1)[None].float() / 255.0
    with torch.no_grad():
        ref = envoltorio(x, texto)
    ref = (ref[0] if isinstance(ref, (tuple, list)) else ref).numpy()
    out = ct.models.MLModel(str(ruta)).predict({"imagen": img, "texto": texto.numpy().astype(np.float32)})["salida"]
    tamano = sum(f.stat().st_size for f in ruta.rglob("*") if f.is_file()) / 1e6
    return {
        "modelo": nombre,
        "fichero": ruta.name,
        "tamano_mb": round(tamano, 1),
        "forma_salida": list(np.asarray(out).shape),
        "bus_pytorch": round(puntuacion_maxima(ref), 4),
        "bus_coreml_fp16": round(puntuacion_maxima(out), 4),
        "segundos_conversion": round(segundos, 1),
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--modelos", nargs="+", default=CANDIDATOS)
    args = parser.parse_args()
    SALIDA_MODELOS.mkdir(parents=True, exist_ok=True)
    ruta_json = RESULTADOS / "exportacion_coreml.json"
    previos = json.loads(ruta_json.read_text()) if ruta_json.exists() else {}
    for nombre in args.modelos:
        previos[nombre] = exportar(nombre)
        print(json.dumps(previos[nombre], ensure_ascii=False), flush=True)
        ruta_json.write_text(json.dumps(previos, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
