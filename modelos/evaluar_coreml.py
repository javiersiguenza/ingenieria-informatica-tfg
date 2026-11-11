# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""D02 — Precisión de las variantes Core ML del detector en la partición de evaluación de COCO/LVIS.

Mismo protocolo que T03 (benchmark/precision_coco_lvis.py: 16 objetos, una consulta por pasada,
positivas + 600 negativas por objeto, AP50 y AP50:95 de 101 puntos), pero ejecutando el
.mlpackage con Core ML en lugar de PyTorch, con el preprocesado que hará la app: letterbox centrado
a 640x640 con relleno gris (114), salida sin NMS decodificada aquí (NMS con IoU 0,7, 100 detecciones).
Así se mide lo que pierde cada compresión respecto a FP16 y si Core ML reproduce el 0,539 de T03.

Uso: poc/.venv/bin/python modelos/evaluar_coreml.py [--variantes fp16 pal8 ...] [--limite 40]
"""

from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path

import coremltools as ct
import numpy as np
import torch
import torchvision
from PIL import Image

RAIZ = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(RAIZ / "benchmark"))
from precision_coco_lvis import (DATOS, EXCLUIDOS, UMBRALES_IOU, cargar_diccionario,  # noqa: E402
                                 cargar_modelo, emparejar, precision_media, seleccionar_imagenes)

COREML = Path(__file__).resolve().parent / "coreml"
RESULTADOS = Path(__file__).resolve().parent / "resultados"
IMGSZ = 640


def letterbox(img: Image.Image) -> tuple[Image.Image, float, int, int]:
    """Redimensiona manteniendo la proporción y centra en 640x640 con gris 114 (como Ultralytics)."""
    w, h = img.size
    r = min(IMGSZ / w, IMGSZ / h)
    nw, nh = round(w * r), round(h * r)
    izq, arr = round((IMGSZ - nw) / 2 - 0.1), round((IMGSZ - nh) / 2 - 0.1)
    lienzo = Image.new("RGB", (IMGSZ, IMGSZ), (114, 114, 114))
    lienzo.paste(img.resize((nw, nh), Image.BILINEAR), (izq, arr))
    return lienzo, r, izq, arr


def decodificar(salida: np.ndarray, r: float, izq: int, arr: int, conf: float = 0.001,
                iou: float = 0.7, max_det: int = 100) -> tuple[np.ndarray, np.ndarray]:
    s = np.asarray(salida, dtype=np.float32)[0]  # (5, 8400)
    mascara = s[4] > conf
    cx, cy, w, h, p = s[:, mascara]
    cajas = np.stack([cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2], axis=1)
    if len(p) == 0:
        return np.zeros((0, 4)), np.zeros(0)
    keep = torchvision.ops.nms(torch.from_numpy(cajas), torch.from_numpy(p), iou)[:max_det].numpy()
    cajas, p = cajas[keep], p[keep]
    cajas[:, [0, 2]] = (cajas[:, [0, 2]] - izq) / r
    cajas[:, [1, 3]] = (cajas[:, [1, 3]] - arr) / r
    return cajas, p


def evaluar(modelo: ct.models.MLModel, imagenes: list[dict], objeto: str, vector: np.ndarray) -> dict:
    todas_punt, todas_etiq, n_gt = [], [], 0
    for im in imagenes:
        img = Image.open(DATOS / "imagenes" / im["ruta"]).convert("RGB")
        entrada, r, izq, arr = letterbox(img)
        det, punt = decodificar(modelo.predict({"imagen": entrada, "texto": vector})["salida"], r, izq, arr)
        cajas = np.array(im["cajas"].get(objeto, []), dtype=float).reshape(-1, 5)
        gt = np.c_[cajas[:, 0], cajas[:, 1], cajas[:, 0] + cajas[:, 2], cajas[:, 1] + cajas[:, 3]]
        ignorar = cajas[:, 4].astype(bool)
        n_gt += int((~ignorar).sum())
        todas_punt.append(punt)
        todas_etiq.append(emparejar(det, punt, gt, ignorar, im["estados"][objeto]))
    punt = np.concatenate(todas_punt)
    etiq = np.concatenate(todas_etiq)
    aps = [precision_media(punt[etiq[:, t] >= 0], etiq[etiq[:, t] >= 0, t], n_gt) for t in range(len(UMBRALES_IOU))]
    return {"imagenes": len(imagenes), "cajas": n_gt, "AP50": round(aps[0], 4),
            "AP50_95": round(float(np.mean(aps)), 4)}


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--variantes", nargs="+", default=["fp16", "pal8", "lin8", "pal6", "pal4"])
    parser.add_argument("--max-negativos", type=int, default=600)
    parser.add_argument("--limite", type=int, default=None, help="imágenes por objeto (prueba rápida)")
    args = parser.parse_args()
    RESULTADOS.mkdir(exist_ok=True)

    datos = json.loads((DATOS / "anotaciones" / "evaluacion.json").read_text())
    diccionario = cargar_diccionario()
    objetos = [o for o in diccionario if o not in EXCLUIDOS]
    seleccion = {o: seleccionar_imagenes(datos["imagenes"], o, args.max_negativos, args.limite) for o in objetos}
    _, vector = cargar_modelo("yoloe-26l")
    vectores = {o: vector(diccionario[o]).numpy().astype(np.float32) for o in objetos}

    ruta_json = RESULTADOS / ("precision_coreml.json" if not args.limite else "prueba_precision_coreml.json")
    resultados = json.loads(ruta_json.read_text()) if ruta_json.exists() else {}
    for variante in args.variantes:
        t0 = time.time()
        modelo = ct.models.MLModel(str(COREML / f"yoloe-26l-{variante}.mlpackage"),
                                   compute_units=ct.ComputeUnit.ALL)
        por_objeto = {}
        for objeto in objetos:
            por_objeto[objeto] = evaluar(modelo, seleccion[objeto], objeto, vectores[objeto])
            print(f"{variante:5s} {objeto:18s} AP50 {por_objeto[objeto]['AP50']:.3f}", flush=True)
        resultados[variante] = {
            "mAP50": round(float(np.nanmean([m["AP50"] for m in por_objeto.values()])), 4),
            "mAP50_95": round(float(np.nanmean([m["AP50_95"] for m in por_objeto.values()])), 4),
            "segundos": round(time.time() - t0),
            "objetos": por_objeto,
        }
        print(f"== {variante}: mAP50 {resultados[variante]['mAP50']:.3f}  "
              f"mAP50:95 {resultados[variante]['mAP50_95']:.3f}  ({resultados[variante]['segundos']} s)", flush=True)
        ruta_json.write_text(json.dumps(resultados, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
