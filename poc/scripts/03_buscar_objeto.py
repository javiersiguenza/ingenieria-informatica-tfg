# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Prueba 3: buscar un objeto en una foto con la misma cadena que usará la app.

Proyecto desarrollado como parte del Trabajo de Fin de Estudios del
Grado en Ingeniería Informática de UNIR.

Solo usa los modelos Core ML generados en la prueba 2 (sin PyTorch en la inferencia):
consulta -> tokens CLIP -> codificador de texto Core ML -> detector Core ML -> cajas.

Uso: python 03_buscar_objeto.py <imagen> <consulta> [<consulta> ...]
"""

import json
import sys
import time
from pathlib import Path

import clip
import coremltools as ct
import numpy as np
import torch
import torchvision
from PIL import Image, ImageDraw

POC_DIR = Path(__file__).resolve().parent.parent
MODELS_DIR = POC_DIR / "models"
RESULTS_DIR = POC_DIR / "results"
IMGSZ = 640
UMBRAL = 0.10
UMBRAL_IOU = 0.5


def letterbox(img: Image.Image):
    """Redimensiona manteniendo proporción y rellena con gris hasta 640x640 (como en el entrenamiento)."""
    escala = IMGSZ / max(img.size)
    nuevo = (round(img.width * escala), round(img.height * escala))
    lienzo = Image.new("RGB", (IMGSZ, IMGSZ), (114, 114, 114))
    pad = ((IMGSZ - nuevo[0]) // 2, (IMGSZ - nuevo[1]) // 2)
    lienzo.paste(img.resize(nuevo, Image.BILINEAR), pad)
    return lienzo, escala, pad


def direccion(cx: float, ancho: float) -> str:
    """Indicación horizontal tal como la daría el guiado por voz."""
    rel = cx / ancho
    if rel < 0.33:
        return "a tu izquierda"
    if rel > 0.66:
        return "a tu derecha"
    return "delante de ti"


def buscar(detector, codificador, img, consulta):
    tokens = clip.tokenize([consulta]).numpy().astype(np.int32)
    t0 = time.perf_counter()
    emb = codificador.predict({"tokens": tokens})["embedding"].astype(np.float32)
    t1 = time.perf_counter()
    lienzo, escala, pad = letterbox(img)
    salida = detector.predict({"imagen": lienzo, "texto": emb.reshape(1, 1, -1)})["salida"][0]
    t2 = time.perf_counter()

    cajas_xywh, puntuaciones = salida[:4].T, salida[4]
    mascara = puntuaciones > UMBRAL
    cajas_xywh, puntuaciones = cajas_xywh[mascara], puntuaciones[mascara]
    xyxy = np.concatenate([cajas_xywh[:, :2] - cajas_xywh[:, 2:] / 2,
                           cajas_xywh[:, :2] + cajas_xywh[:, 2:] / 2], axis=1)
    keep = torchvision.ops.nms(torch.from_numpy(xyxy), torch.from_numpy(puntuaciones), UMBRAL_IOU).numpy()

    detecciones = []
    for i in keep[:5]:
        x1, y1, x2, y2 = xyxy[i]
        caja = [(x1 - pad[0]) / escala, (y1 - pad[1]) / escala, (x2 - pad[0]) / escala, (y2 - pad[1]) / escala]
        detecciones.append({
            "puntuacion": round(float(puntuaciones[i]), 3),
            "caja": [round(v) for v in caja],
            "direccion": direccion((caja[0] + caja[2]) / 2, img.width),
        })
    tiempos = {"ms_texto": round((t1 - t0) * 1000, 1), "ms_detector": round((t2 - t1) * 1000, 1)}
    return detecciones, tiempos


def dibujar(img, detecciones, consulta, ruta):
    lienzo = img.copy()
    dibujo = ImageDraw.Draw(lienzo)
    grosor = max(3, img.width // 300)
    for n, d in enumerate(detecciones):
        color = (230, 60, 40) if n == 0 else (250, 180, 40)
        dibujo.rectangle(d["caja"], outline=color, width=grosor)
        dibujo.text((d["caja"][0] + 6, d["caja"][1] + 4), f'{consulta} {d["puntuacion"]:.2f}', fill=color)
    lienzo.save(ruta, quality=90)


def main(imagen: str, *consultas: str) -> None:
    detector = ct.models.MLModel(str(MODELS_DIR / "yolov8s-worldv2-texto.mlpackage"))
    codificador = ct.models.MLModel(str(MODELS_DIR / "clip-vitb32-texto.mlpackage"))
    img = Image.open(imagen).convert("RGB")
    buscar(detector, codificador, img, "warm up")

    informe = {"imagen": Path(imagen).name, "consultas": []}
    for consulta in consultas:
        detecciones, tiempos = buscar(detector, codificador, img, consulta)
        salida = RESULTS_DIR / f"03_{Path(imagen).stem}_{consulta.replace(' ', '-')}.jpg"
        dibujar(img, detecciones, consulta, salida)
        informe["consultas"].append({"consulta": consulta, **tiempos, "detecciones": detecciones,
                                     "imagen_resultado": salida.name})
    print(json.dumps(informe, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main(*sys.argv[1:])
