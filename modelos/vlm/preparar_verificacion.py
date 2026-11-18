# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""D14 (1/2) — Conjunto de verificación «¿es esto?» a partir de las detecciones reales del detector.

La ruta lenta (RF-07, AD-10) sirve para resolver una duda sobre una detección que la app ya ha
confirmado: «¿esto es de verdad un ratón?». Por eso el conjunto no son fotos cualquiera, sino las
detecciones que el detector de la app (YOLOE-26 L pal8, con el umbral calibrado de cada objeto en
D04) da por buenas en la partición de CALIBRACIÓN de COCO/LVIS:

  acierto (verdad = sí)     la mejor detección supera el umbral y coincide (IoU ≥ 0,5) con una caja
                            anotada del objeto
  alarma falsa (verdad = no) la mejor detección supera el umbral y el objeto no está en la imagen
                            (N) o está anotado de forma exhaustiva (P) y la caja no coincide

Se omiten las dudosas: imágenes no exhaustivas (p) sin coincidencia y coincidencias con iscrowd.
Así el VLM se evalúa exactamente donde actuaría: si rechaza las alarmas falsas sin rechazar los
aciertos, mejora la precisión de la app; si no, no aporta.

Se parte de la caché de D04 (modelos/cache/calibracion, que tiene puntuaciones y etiquetas pero no
cajas) y se vuelve a pasar el detector solo por las imágenes elegidas para recuperar la caja. El
recorte añade un 50 % de margen por lado (mínimo 128 px) (el VLM necesita algo de contexto) y es lo que la app
recorta del fotograma.

Salida (sin versionar: las imágenes de COCO son de Flickr):
  modelos/vlm/datos/recortes/<objeto>_<imagen>.jpg
  modelos/vlm/datos/manifiesto.json

Uso: poc/.venv/bin/python modelos/vlm/preparar_verificacion.py [--por-clase 8]
"""

from __future__ import annotations

import argparse
import json
import random
import sys
from pathlib import Path

import numpy as np

DIR = Path(__file__).resolve().parent
MODELOS = DIR.parent
RAIZ = MODELOS.parent
sys.path.insert(0, str(MODELOS))
sys.path.insert(0, str(MODELOS / "diccionario"))
import diccionario  # noqa: E402

DATOS = RAIZ / "datos" / "coco_lvis"
ANOTACIONES = DATOS / "anotaciones" / "completo" / "calibracion.json"
CONSULTAS = RAIZ / "app" / "BuscaObjetos" / "Generado" / "consultas.json"
CACHE = MODELOS / "cache" / "calibracion"
SALIDA = DIR / "datos"
MARGEN = 0.5
LADO_MIN = 128


def recortar(img, caja: np.ndarray):
    """Caja (x1, y1, x2, y2) ampliada un MARGEN por lado, dentro de la imagen y de LADO_MIN px como mínimo."""
    x1, y1, x2, y2 = caja
    w, h = x2 - x1, y2 - y1
    mx, my = max(w * MARGEN, (LADO_MIN - w) / 2), max(h * MARGEN, (LADO_MIN - h) / 2)
    return img.crop((max(0, round(x1 - mx)), max(0, round(y1 - my)),
                     min(img.width, round(x2 + mx)), min(img.height, round(y2 + my))))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--por-clase", type=int, default=8, help="aciertos y alarmas falsas por objeto")
    parser.add_argument("--minimo", type=int, default=3, help="mínimo de cada clase para incluir el objeto")
    args = parser.parse_args()

    import coremltools as ct
    from PIL import Image
    from evaluar_coreml import COREML, decodificar, letterbox

    consultas = {e["id"]: e for e in json.loads(CONSULTAS.read_text())}
    imagenes = {im["id"]: im for im in json.loads(ANOTACIONES.read_text())["imagenes"]}
    objetos = [o for o in diccionario.cargar() if (CACHE / f"{o.id}.json").exists()]
    modelo = ct.models.MLModel(str(COREML / "yoloe-26l-pal8.mlpackage"), compute_units=ct.ComputeUnit.ALL)

    (SALIDA / "recortes").mkdir(parents=True, exist_ok=True)
    muestras, resumen = [], {}
    for o in objetos:
        umbral = float(consultas[o.id]["umbral"])
        candidatas = {True: [], False: []}
        for im in json.loads((CACHE / f"{o.id}.json").read_text())["imagenes"]:
            if not im["punt"] or im["punt"][0] < umbral:
                continue
            etiq, estado = im["etiq"][0], im["estado"]
            if etiq == 1:
                candidatas[True].append(im["id"])
            elif estado == "N" or (estado == "P" and etiq == 0):
                candidatas[False].append(im["id"])
        if min(len(candidatas[True]), len(candidatas[False])) < args.minimo:
            continue
        rng = random.Random(f"d14-{o.id}")
        vector = np.array(consultas[o.id]["vector"], dtype=np.float32).reshape(1, 1, -1)
        for verdad in (True, False):
            ids = sorted(candidatas[verdad])
            rng.shuffle(ids)
            for id_img in ids[: args.por_clase]:
                info = imagenes[id_img]
                img = Image.open(DATOS / "imagenes" / info["ruta"]).convert("RGB")
                entrada, r, izq, arr = letterbox(img)
                det, punt = decodificar(modelo.predict({"imagen": entrada, "texto": vector})["salida"], r, izq, arr)
                fichero = f"{o.id}_{id_img}.jpg"
                recortar(img, det[0]).save(SALIDA / "recortes" / fichero, quality=92)
                muestras.append({"objeto": o.id, "en": " or ".join(o.en), "imagen": id_img, "verdad": verdad,
                                 "puntuacion": round(float(punt[0]), 4), "umbral": umbral,
                                 "caja": [round(float(v), 1) for v in det[0]], "recorte": fichero})
        resumen[o.id] = {"aciertos": len(candidatas[True]), "alarmas": len(candidatas[False])}
        print(f"{o.id:18s} aciertos {len(candidatas[True]):4d}  alarmas {len(candidatas[False]):3d}", flush=True)

    (SALIDA / "manifiesto.json").write_text(json.dumps(
        {"particion": "calibracion", "detector": "yoloe-26l-pal8", "margen": MARGEN,
         "objetos": resumen, "muestras": muestras}, ensure_ascii=False, indent=1))
    n_si = sum(m["verdad"] for m in muestras)
    print(f"\n{len(resumen)} objetos, {len(muestras)} recortes ({n_si} sí, {len(muestras) - n_si} no)")


if __name__ == "__main__":
    main()
