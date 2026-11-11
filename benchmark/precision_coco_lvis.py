# SPDX-License-Identifier: AGPL-3.0-only
"""T03 — Precisión de los detectores candidatos en la partición de evaluación de COCO/LVIS.

Proyecto desarrollado como parte del Trabajo de Fin de Estudios del
Grado en Ingeniería Informática de UNIR.

Compara detectores de vocabulario abierto preentrenados (sin reentrenar) con los objetos del
diccionario de la app. Igual que en la app, cada consulta se ejecuta sola (una clase por pasada):
el vector de texto es la media normalizada de las formulaciones en inglés del diccionario
(«prompt ensembling»). Métricas por objeto, al estilo COCO:

  - AP50 y AP50:95 (interpolación de 101 puntos, emparejamiento voraz por puntuación).
  - R@100 con IoU 0,5 (exhaustividad máxima, sin umbral).

Reglas de los estados de T01 (ver datos/coco_lvis/README.md):
  P  positivo exhaustivo  -> aciertos, fallos y falsos positivos.
  p  positivo no exhaustivo -> solo cuentan las cajas anotadas; las detecciones sin pareja se ignoran.
  N  negativo verificado  -> toda detección es falso positivo.
  Cajas con ignorar=1 (iscrowd de COCO): la detección que cae en ellas no cuenta.

Los negativos de los objetos de COCO (más de 5.000 por objeto) se submuestrean de forma
determinista (--max-negativos, semilla 2026) para que el benchmark quepa en una tarde; la
comparación entre modelos usa exactamente las mismas imágenes.

Uso (desde la raíz del repo, con el entorno de poc/):
  poc/.venv/bin/python benchmark/precision_coco_lvis.py                 # los 9 candidatos
  poc/.venv/bin/python benchmark/precision_coco_lvis.py --modelos yoloe-26s --limite 50   # prueba rápida
"""

from __future__ import annotations

import argparse
import gc
import importlib.util
import json
import random
import time
from pathlib import Path

import numpy as np
import torch

RAIZ = Path(__file__).resolve().parent.parent
DATOS = RAIZ / "datos" / "coco_lvis"
PESOS = Path(__file__).resolve().parent / "modelos"
RESULTADOS = Path(__file__).resolve().parent / "resultados"

CANDIDATOS = [
    "yolov8s-worldv2", "yolov8m-worldv2", "yolov8l-worldv2",
    "yoloe-11s", "yoloe-11m", "yoloe-11l",
    "yoloe-26s", "yoloe-26m", "yoloe-26l",
]
# «gafas negras» comparte etiquetas con «gafas» (COCO/LVIS no anotan color): no se evalúa aquí.
EXCLUIDOS = {"gafas negras"}
UMBRALES_IOU = np.linspace(0.5, 0.95, 10)


def cargar_diccionario() -> dict[str, list[str]]:
    """Formulaciones en inglés por objeto: fuente única en poc/scripts/05_vectores_consultas.py."""
    ruta = RAIZ / "poc" / "scripts" / "05_vectores_consultas.py"
    spec = importlib.util.spec_from_file_location("vectores_consultas", ruta)
    modulo = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(modulo)
    return {es: formulaciones for es, formulaciones, _ in modulo.DICCIONARIO}


def cargar_modelo(nombre: str):
    """Devuelve (modelo ultralytics, función texto -> embedding normalizado (1, 1, D))."""
    from ultralytics import YOLOE, YOLOWorld

    if "world" in nombre:
        modelo = YOLOWorld(str(PESOS / f"{nombre}.pt"))
        red = modelo.model

        def embedding(formulaciones):
            return red.get_text_pe(formulaciones, cache_clip_model=True)  # (1, n, 512) normalizado
    else:
        # Solo la cabeza de detección: los pesos -seg se cargan en la arquitectura sin máscaras.
        modelo = YOLOE(str(PESOS / f"{nombre}.yaml") if (PESOS / f"{nombre}.yaml").exists() else f"{nombre}.yaml")
        modelo.load(str(PESOS / f"{nombre}-seg.pt"))
        red = modelo.model

        def embedding(formulaciones):
            return red.get_text_pe(formulaciones, cache_clip_model=True)  # (1, n, 512) tras RepRTA, normalizado

    def vector(formulaciones):
        e = embedding(formulaciones).float().mean(dim=1, keepdim=True)
        return torch.nn.functional.normalize(e, dim=-1)

    return modelo, vector


def fijar_consulta(modelo, nombre: str, objeto: str, vector: torch.Tensor) -> None:
    if "world" in nombre:
        modelo.model.txt_feats = vector.to(next(modelo.model.parameters()).dtype)
        modelo.model.model[-1].nc = 1
        modelo.model.names = {0: objeto}
    else:
        modelo.model.set_classes([objeto], vector)
    # El predictor de ultralytics guarda su propia copia (fusionada) de la red al crearse: se
    # descarta para que la siguiente predicción use la consulta nueva.
    modelo.predictor = None
    gc.collect()
    if torch.backends.mps.is_available():
        torch.mps.empty_cache()  # sin esto, cada predictor descartado deja su memoria en la GPU (14 GB tras 3 modelos)


def iou(cajas_a: np.ndarray, cajas_b: np.ndarray) -> np.ndarray:
    """IoU entre cajas xyxy: (n, 4) x (m, 4) -> (n, m)."""
    if len(cajas_a) == 0 or len(cajas_b) == 0:
        return np.zeros((len(cajas_a), len(cajas_b)))
    x1 = np.maximum(cajas_a[:, None, 0], cajas_b[None, :, 0])
    y1 = np.maximum(cajas_a[:, None, 1], cajas_b[None, :, 1])
    x2 = np.minimum(cajas_a[:, None, 2], cajas_b[None, :, 2])
    y2 = np.minimum(cajas_a[:, None, 3], cajas_b[None, :, 3])
    inter = np.clip(x2 - x1, 0, None) * np.clip(y2 - y1, 0, None)
    area_a = (cajas_a[:, 2] - cajas_a[:, 0]) * (cajas_a[:, 3] - cajas_a[:, 1])
    area_b = (cajas_b[:, 2] - cajas_b[:, 0]) * (cajas_b[:, 3] - cajas_b[:, 1])
    return inter / (area_a[:, None] + area_b[None, :] - inter + 1e-9)


def emparejar(det: np.ndarray, puntuaciones: np.ndarray, gt: np.ndarray, ignorar: np.ndarray,
              estado: str) -> np.ndarray:
    """Etiqueta cada detección por umbral de IoU: 1 acierto, 0 falso positivo, -1 no cuenta.

    Devuelve (n_det, n_umbrales). Emparejamiento voraz por puntuación descendente, como COCO:
    primero contra cajas válidas libres; si no, contra cajas iscrowd (se ignora).
    """
    orden = np.argsort(-puntuaciones)
    etiquetas = np.zeros((len(det), len(UMBRALES_IOU)), dtype=np.int8)
    if estado == "N" or len(gt) == 0:
        return etiquetas
    matriz = iou(det[orden], gt)
    for t, umbral in enumerate(UMBRALES_IOU):
        libres = ~ignorar.copy()
        for k, i in enumerate(orden):
            candidatas = np.where(libres & (matriz[k] >= umbral))[0]
            if len(candidatas):
                j = candidatas[np.argmax(matriz[k, candidatas])]
                libres[j] = False
                etiquetas[i, t] = 1
            elif np.any(ignorar & (matriz[k] >= umbral)):
                etiquetas[i, t] = -1
            elif estado == "p":
                etiquetas[i, t] = -1  # positivo no exhaustivo: puede ser una instancia sin anotar
    return etiquetas


def precision_media(puntuaciones: np.ndarray, aciertos: np.ndarray, n_gt: int) -> float:
    """AP con interpolación de 101 puntos (COCO). aciertos: 1/0, ya sin los que no cuentan."""
    if n_gt == 0:
        return float("nan")
    if len(puntuaciones) == 0:
        return 0.0
    orden = np.argsort(-puntuaciones, kind="mergesort")
    tp = np.cumsum(aciertos[orden])
    fp = np.cumsum(1 - aciertos[orden])
    recall = tp / n_gt
    precision = tp / np.maximum(tp + fp, 1e-9)
    precision = np.maximum.accumulate(precision[::-1])[::-1]
    puntos = np.linspace(0, 1, 101)
    idx = np.searchsorted(recall, puntos, side="left")
    return float(np.mean([precision[i] if i < len(precision) else 0.0 for i in idx]))


def seleccionar_imagenes(imagenes: list[dict], objeto: str, max_negativos: int, limite: int | None):
    positivas = [im for im in imagenes if im["estados"].get(objeto) in ("P", "p")]
    negativas = [im for im in imagenes if im["estados"].get(objeto) == "N"]
    negativas.sort(key=lambda im: im["id"])
    random.Random(f"2026-{objeto}").shuffle(negativas)
    seleccion = positivas + negativas[:max_negativos]
    if limite:
        seleccion = positivas[: limite // 2] + negativas[: limite - limite // 2]
    return seleccion


def evaluar_objeto(modelo, imagenes: list[dict], objeto: str, lote: int, device: str, imgsz: int):
    todas_punt, todas_etiq, n_gt = [], [], 0
    rutas = [str(DATOS / "imagenes" / im["ruta"]) for im in imagenes]
    for inicio in range(0, len(rutas), lote):
        resultados = modelo.predict(rutas[inicio:inicio + lote], imgsz=imgsz, conf=0.001, iou=0.7,
                                    max_det=100, device=device, verbose=False)
        for im, r in zip(imagenes[inicio:inicio + lote], resultados):
            estado = im["estados"][objeto]
            cajas = np.array(im["cajas"].get(objeto, []), dtype=float).reshape(-1, 5)
            gt = np.c_[cajas[:, 0], cajas[:, 1], cajas[:, 0] + cajas[:, 2], cajas[:, 1] + cajas[:, 3]]
            ignorar = cajas[:, 4].astype(bool)
            n_gt += int((~ignorar).sum())
            det = r.boxes.xyxy.cpu().numpy()
            punt = r.boxes.conf.cpu().numpy()
            todas_punt.append(punt)
            todas_etiq.append(emparejar(det, punt, gt, ignorar, estado))
    punt = np.concatenate(todas_punt) if todas_punt else np.zeros(0)
    etiq = np.concatenate(todas_etiq) if todas_etiq else np.zeros((0, len(UMBRALES_IOU)), dtype=np.int8)
    aps = []
    for t in range(len(UMBRALES_IOU)):
        cuenta = etiq[:, t] >= 0
        aps.append(precision_media(punt[cuenta], etiq[cuenta, t], n_gt))
    recall100 = float((etiq[:, 0] == 1).sum() / n_gt) if n_gt else float("nan")
    return {
        "imagenes": len(imagenes),
        "positivas": sum(im["estados"][objeto] in ("P", "p") for im in imagenes),
        "cajas": n_gt,
        "AP50": round(aps[0], 4),
        "AP50_95": round(float(np.mean(aps)), 4),
        "R100_50": round(recall100, 4),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--modelos", nargs="+", default=CANDIDATOS)
    parser.add_argument("--particion", default="evaluacion")
    parser.add_argument("--max-negativos", type=int, default=600)
    parser.add_argument("--limite", type=int, default=None, help="imágenes por objeto (prueba rápida)")
    parser.add_argument("--lote", type=int, default=16)
    parser.add_argument("--imgsz", type=int, default=640)
    parser.add_argument("--device", default="mps" if torch.backends.mps.is_available() else "cpu")
    args = parser.parse_args()

    RESULTADOS.mkdir(exist_ok=True)
    datos = json.loads((DATOS / "anotaciones" / f"{args.particion}.json").read_text())
    diccionario = cargar_diccionario()
    objetos = [o for o in diccionario if o not in EXCLUIDOS]
    seleccion = {o: seleccionar_imagenes(datos["imagenes"], o, args.max_negativos, args.limite) for o in objetos}

    for nombre in args.modelos:
        salida = RESULTADOS / f"precision_{nombre}.json"
        if salida.exists() and not args.limite:
            print(f"{nombre}: ya evaluado ({salida.name}), se omite")
            continue
        t0 = time.time()
        modelo, vector = cargar_modelo(nombre)
        por_objeto = {}
        for objeto in objetos:
            fijar_consulta(modelo, nombre, objeto, vector(diccionario[objeto]))
            por_objeto[objeto] = evaluar_objeto(modelo, seleccion[objeto], objeto, args.lote, args.device, args.imgsz)
            por_objeto[objeto]["formulaciones"] = diccionario[objeto]
            m = por_objeto[objeto]
            print(f"{nombre:16s} {objeto:18s} AP50 {m['AP50']:.3f}  AP50:95 {m['AP50_95']:.3f}  "
                  f"R@100 {m['R100_50']:.3f}  ({m['imagenes']} imágenes)", flush=True)
        resumen = {
            "modelo": nombre,
            "particion": args.particion,
            "max_negativos": args.max_negativos,
            "imgsz": args.imgsz,
            "dispositivo": args.device,
            "segundos": round(time.time() - t0),
            "mAP50": round(float(np.nanmean([m["AP50"] for m in por_objeto.values()])), 4),
            "mAP50_95": round(float(np.nanmean([m["AP50_95"] for m in por_objeto.values()])), 4),
            "mR100_50": round(float(np.nanmean([m["R100_50"] for m in por_objeto.values()])), 4),
            "objetos": por_objeto,
        }
        if args.limite:
            salida = RESULTADOS / f"prueba_{nombre}.json"
        salida.write_text(json.dumps(resumen, indent=2, ensure_ascii=False))
        print(f"== {nombre}: mAP50 {resumen['mAP50']:.3f}  mAP50:95 {resumen['mAP50_95']:.3f}  "
              f"({resumen['segundos']} s) -> {salida.name}", flush=True)


if __name__ == "__main__":
    main()
