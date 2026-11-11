# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Prueba 6: calibrar la puntuación del detector según la formulación de la consulta.

Proyecto desarrollado como parte del Trabajo de Fin de Estudios del
Grado en Ingeniería Informática de UNIR.

Para cada formulación (y para la media de todas, "prompt ensembling"), mide la puntuación máxima
en imágenes donde el objeto SÍ está y donde NO está. Un buen umbral debe quedar entre ambas.

Uso: python 06_calibrar_consultas.py <variante> <img_con_objeto> <img_sin_objeto> <formulación> [...]
"""

import json
import sys
from pathlib import Path

import clip
import coremltools as ct
import numpy as np
from PIL import Image

POC_DIR = Path(__file__).resolve().parent.parent
MODELS_DIR = POC_DIR / "models"
RESULTS_DIR = POC_DIR / "results"
IMGSZ = 640


def letterbox(img: Image.Image) -> Image.Image:
    escala = IMGSZ / max(img.size)
    nuevo = (round(img.width * escala), round(img.height * escala))
    lienzo = Image.new("RGB", (IMGSZ, IMGSZ), (114, 114, 114))
    lienzo.paste(img.resize(nuevo, Image.BILINEAR), ((IMGSZ - nuevo[0]) // 2, (IMGSZ - nuevo[1]) // 2))
    return lienzo


def main(variante: str, con: str, sin: str, *formulaciones: str) -> None:
    codificador = ct.models.MLModel(str(MODELS_DIR / "clip-vitb32-texto.mlpackage"))
    detector = ct.models.MLModel(str(MODELS_DIR / f"{variante}-texto.mlpackage"))
    imagenes = {"con": letterbox(Image.open(con).convert("RGB")), "sin": letterbox(Image.open(sin).convert("RGB"))}

    vectores = {}
    for f in formulaciones:
        v = codificador.predict({"tokens": clip.tokenize([f]).numpy().astype(np.int32)})["embedding"].ravel()
        vectores[f] = v / np.linalg.norm(v)
    media = np.mean(list(vectores.values()), axis=0)
    vectores["MEDIA (ensembling)"] = media / np.linalg.norm(media)

    filas = []
    for nombre, v in vectores.items():
        texto = v.astype(np.float32).reshape(1, 1, -1)
        puntuaciones = {k: float(detector.predict({"imagen": img, "texto": texto})["salida"][0, 4].max())
                        for k, img in imagenes.items()}
        filas.append({"consulta": nombre, "con_objeto": round(puntuaciones["con"], 3),
                      "sin_objeto": round(puntuaciones["sin"], 3),
                      "margen": round(puntuaciones["con"] - puntuaciones["sin"], 3)})
    for fila in filas:
        print(f'{fila["consulta"]:<22} con={fila["con_objeto"]:.3f}  sin={fila["sin_objeto"]:.3f}  margen={fila["margen"]:+.3f}')
    salida = RESULTS_DIR / f"06_calibracion_{variante}.json"
    salida.write_text(json.dumps({"variante": variante, "con": Path(con).name, "sin": Path(sin).name,
                                  "resultados": filas}, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main(*sys.argv[1:])
