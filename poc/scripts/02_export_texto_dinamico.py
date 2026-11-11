# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Prueba 2 (plan A): YOLO-World en Core ML con el texto como entrada en tiempo de ejecución.

Proyecto desarrollado como parte del Trabajo de Fin de Estudios del
Grado en Ingeniería Informática de UNIR.

Genera dos modelos Core ML:
  - detector: entradas imagen (1x3x640x640) + embedding de texto (1x1x512)
  - codificador de texto CLIP ViT-B/32: tokens (1x77) -> embedding normalizado (1x512)
y comprueba que las salidas de Core ML coinciden con las de PyTorch.
"""

import json
import time
from pathlib import Path

import coremltools as ct
import numpy as np
import torch
from torch import nn
from ultralytics import YOLOWorld
from ultralytics.nn.modules import Detect

POC_DIR = Path(__file__).resolve().parent.parent
MODELS_DIR = POC_DIR / "models"
RESULTS_DIR = POC_DIR / "results"
IMGSZ = 640


class DetectorConTexto(nn.Module):
    """Envuelve WorldModel para que el embedding de texto sea una entrada del grafo."""

    def __init__(self, world_model):
        super().__init__()
        self.world = world_model

    def forward(self, imagen, texto):
        return self.world.predict(imagen, txt_feats=texto)


class CodificadorTexto(nn.Module):
    """Codificador de texto de CLIP con normalización L2 incluida."""

    def __init__(self, clip_model):
        super().__init__()
        self.clip = clip_model

    def forward(self, tokens):
        emb = self.clip.encode_text(tokens)
        return emb / emb.norm(dim=-1, keepdim=True)


def preparar_world(variante: str):
    yolo = YOLOWorld(str(MODELS_DIR / f"{variante}.pt"))
    world = yolo.model.float().eval().fuse()
    world.set_classes(["glasses"])
    for m in world.modules():
        if isinstance(m, Detect):
            m.export, m.format, m.dynamic = True, "coreml", False
    return world


def exportar_detector(world, variante: str):
    imagen = torch.rand(1, 3, IMGSZ, IMGSZ)
    texto = world.txt_feats.clone()
    envoltorio = DetectorConTexto(world).eval()
    with torch.no_grad():
        ref = envoltorio(imagen, texto)
        traza = torch.jit.trace(envoltorio, (imagen, texto), strict=False)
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
    ruta = MODELS_DIR / f"{variante}-texto.mlpackage"
    mlmodel.save(str(ruta))
    return ruta, envoltorio


def exportar_codificador_texto():
    from ultralytics.nn.text_model import build_text_model
    import clip

    envoltura = build_text_model("clip:ViT-B/32", device=torch.device("cpu"))
    codificador = CodificadorTexto(envoltura.model).float().eval()
    tokens = clip.tokenize(["glasses"]).to(torch.int32)
    with torch.no_grad():
        traza = torch.jit.trace(codificador, tokens.long())
    mlmodel = ct.convert(
        traza,
        inputs=[ct.TensorType(name="tokens", shape=tokens.shape, dtype=np.int32)],
        outputs=[ct.TensorType(name="embedding")],
        minimum_deployment_target=ct.target.iOS17,
        compute_precision=ct.precision.FLOAT16,
    )
    ruta = MODELS_DIR / "clip-vitb32-texto.mlpackage"
    mlmodel.save(str(ruta))
    return ruta, codificador


def comparar_detector(ruta, envoltorio, world, consultas):
    from PIL import Image
    from ultralytics.utils import ASSETS

    mlmodel = ct.models.MLModel(str(ruta))
    img = Image.open(ASSETS / "bus.jpg").convert("RGB").resize((IMGSZ, IMGSZ))
    x = torch.from_numpy(np.asarray(img)).permute(2, 0, 1)[None].float() / 255.0
    filas = []
    for consulta in consultas:
        texto = world.get_text_pe([consulta])
        with torch.no_grad():
            ref = envoltorio(x, texto)
        ref = (ref[0] if isinstance(ref, (tuple, list)) else ref).numpy()
        t0 = time.perf_counter()
        out = mlmodel.predict({"imagen": img, "texto": texto.numpy().astype(np.float32)})["salida"]
        ms = (time.perf_counter() - t0) * 1000
        filas.append({
            "consulta": consulta,
            "max_score_pytorch": round(float(ref[0, 4:].max()), 3),
            "max_score_coreml": round(float(out[0, 4:].max()), 3),
            "ms_mac": round(ms, 1),
        })
    return filas


def comparar_codificador(ruta, codificador):
    import clip

    mlmodel = ct.models.MLModel(str(ruta))
    tokens = clip.tokenize(["remote control"])
    with torch.no_grad():
        ref = codificador(tokens).numpy()
    out = mlmodel.predict({"tokens": tokens.numpy().astype(np.int32)})["embedding"]
    return round(float((ref * out).sum() / (np.linalg.norm(ref) * np.linalg.norm(out))), 4)


def main(variante: str = "yolov8s-worldv2") -> None:
    RESULTS_DIR.mkdir(exist_ok=True)
    world = preparar_world(variante)

    ruta_det, envoltorio = exportar_detector(world, variante)
    ruta_txt, codificador = exportar_codificador_texto()

    resultado = {
        "prueba": "02_texto_dinamico",
        "detector": ruta_det.name,
        "codificador_texto": ruta_txt.name,
        "detector_vs_pytorch": comparar_detector(ruta_det, envoltorio, world, ["bus", "person", "glasses"]),
        "coseno_codificador_coreml_vs_pytorch": comparar_codificador(ruta_txt, codificador),
    }
    (RESULTS_DIR / f"02_{variante}.json").write_text(json.dumps(resultado, indent=2, ensure_ascii=False))
    print(json.dumps(resultado, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
