# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""D04 — Calibración del umbral de confianza de cada objeto del diccionario con COCO/LVIS.

El detector de vocabulario abierto puntúa de forma muy distinta según el objeto (en la prueba de
concepto, «ratón» daba 0,30 a un portátil y «gafas» solo 0,18 a unas gafas reales), así que un
umbral común no sirve (AD-07, RF-16 b). Aquí se fija uno por objeto, sin etiquetar nada a mano, en
la partición de CALIBRACIÓN de datos/coco_lvis (--diccionario completo), que no comparte imágenes con
la de evaluación (V02).

Cada imagen se procesa como en la app: el detector Core ML pal8 con el vector de consultas.json
(el mismo que lleva la app), letterbox a 640, NMS, y la app se queda con la detección de MAYOR
puntuación que supere el umbral. Con un umbral t, cada imagen da:

  N (el objeto no está)        alarma falsa si la mejor puntuación ≥ t
  P (todas las cajas anotadas) acierto si la mejor ≥ t y coincide con una caja (IoU ≥ 0,5);
                               error de posición si la mejor ≥ t y no coincide; fallo si < t
  p (no exhaustivo)            como P, pero el error de posición no cuenta (puede ser una
                               instancia sin anotar)

Criterio (decidido el 2026-11-12): el umbral del objeto es
el MENOR t de la rejilla con una tasa de alarmas falsas en negativos ≤ α = 2 % y nunca por debajo
de un suelo (0,10). Con α = 5 % (la primera propuesta) 104 de 137 umbrales caían en el suelo: en las
fotos de COCO casi ningún objeto llega a ese 5 %, así que el suelo decidía más que los datos. La tasa
de alarmas no depende de la proporción de positivos y negativos de la muestra (la precisión sí); es
por fotograma y ANTES del filtro de tamaño con LiDAR y de la confirmación k de n, que la reducen más.
Objetos con pocos datos (< 20 positivas o < 100 negativas) y los que no están en COCO/LVIS reciben
el umbral por defecto, que es también el de los objetos fuera del diccionario (codificador de
respaldo): el percentil 75 de los umbrales calibrados, es decir, el que cumple el criterio en 3 de
cada 4 objetos conocidos.

Fases (la primera se guarda en caché y se reanuda; la segunda tarda segundos):
  1. inferencia: modelos/cache/calibracion/<id>.json con las 10 mejores detecciones por imagen
  2. umbrales:   modelos/diccionario/umbrales.csv (versionado; lo lee generar_diccionario.py) y
                 modelos/resultados/calibracion.json (curvas, resumen y comparación con un umbral
                 global único)

Uso: poc/.venv/bin/python modelos/calibrar_umbrales.py [--alfa 0.05] [--solo-analisis] [--limite 40]
"""

from __future__ import annotations

import argparse
import csv
import json
import random
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np

DIR = Path(__file__).resolve().parent
RAIZ = DIR.parent
sys.path.insert(0, str(DIR / "diccionario"))
import diccionario  # noqa: E402

DATOS = RAIZ / "datos" / "coco_lvis"
ANOTACIONES = DATOS / "anotaciones" / "completo" / "calibracion.json"
CONSULTAS = RAIZ / "app" / "BuscaObjetos" / "Generado" / "consultas.json"
CACHE = DIR / "cache" / "calibracion"
UMBRALES = DIR / "diccionario" / "umbrales.csv"
RESULTADOS = DIR / "resultados" / "calibracion.json"
ID_POR_DEFECTO = "_por_defecto"

REJILLA = np.round(np.arange(0.01, 0.951, 0.005), 3)
MAX_POSITIVAS = 400
MAX_NEGATIVAS = 600
MIN_POSITIVAS = 20
MIN_NEGATIVAS = 100
TOP_DETECCIONES = 10
IOU_ACIERTO = 0.5


# ---------------------------------------------------------------- fase 1: inferencia

def seleccionar(imagenes: list[dict], objeto: str, max_pos: int, max_neg: int) -> list[dict]:
    """Positivas (primero las exhaustivas) y negativas, submuestreadas de forma determinista."""
    rng = random.Random(f"2026-{objeto}")
    pos = sorted((im for im in imagenes if im["estados"].get(objeto) == "P"), key=lambda im: im["id"])
    pos_ne = sorted((im for im in imagenes if im["estados"].get(objeto) == "p"), key=lambda im: im["id"])
    neg = sorted((im for im in imagenes if im["estados"].get(objeto) == "N"), key=lambda im: im["id"])
    for lista in (pos, pos_ne, neg):
        rng.shuffle(lista)
    return (pos + pos_ne)[:max_pos] + neg[:max_neg]


def iou(caja: np.ndarray, gt: np.ndarray) -> np.ndarray:
    x1 = np.maximum(caja[0], gt[:, 0])
    y1 = np.maximum(caja[1], gt[:, 1])
    x2 = np.minimum(caja[2], gt[:, 2])
    y2 = np.minimum(caja[3], gt[:, 3])
    inter = np.clip(x2 - x1, 0, None) * np.clip(y2 - y1, 0, None)
    area = (caja[2] - caja[0]) * (caja[3] - caja[1]) + (gt[:, 2] - gt[:, 0]) * (gt[:, 3] - gt[:, 1]) - inter
    return inter / np.maximum(area, 1e-9)


def etiquetar(det: np.ndarray, cajas: list) -> list[int]:
    """1 si la detección coincide con una caja válida, -1 si solo con una iscrowd, 0 si con ninguna."""
    c = np.array(cajas, dtype=float).reshape(-1, 5)
    gt = np.c_[c[:, 0], c[:, 1], c[:, 0] + c[:, 2], c[:, 1] + c[:, 3]]
    ignorar = c[:, 4].astype(bool)
    etiquetas = []
    for caja in det:
        if not len(gt):
            etiquetas.append(0)
            continue
        solape = iou(caja, gt) >= IOU_ACIERTO
        etiquetas.append(1 if np.any(solape & ~ignorar) else -1 if np.any(solape & ignorar) else 0)
    return etiquetas


def inferir(objetos: list[str], vectores: dict[str, np.ndarray], imagenes: list[dict], variante: str,
            limite: int | None) -> None:
    import coremltools as ct
    from PIL import Image
    sys.path.insert(0, str(DIR))
    from evaluar_coreml import COREML, decodificar, letterbox

    CACHE.mkdir(parents=True, exist_ok=True)
    modelo = ct.models.MLModel(str(COREML / f"yoloe-26l-{variante}.mlpackage"), compute_units=ct.ComputeUnit.ALL)

    def preparar(im: dict):
        return letterbox(Image.open(DATOS / "imagenes" / im["ruta"]).convert("RGB"))

    with ThreadPoolExecutor(6) as hilos:
        for n, objeto in enumerate(objetos, 1):
            ruta = CACHE / f"{objeto}.json"
            if ruta.exists() and not limite:
                continue
            seleccion = seleccionar(imagenes, objeto, MAX_POSITIVAS, MAX_NEGATIVAS)
            if limite:
                seleccion = seleccion[: limite // 2] + seleccion[-(limite - limite // 2):]
            t0 = time.time()
            salida = []
            vector = vectores[objeto].reshape(1, 1, -1).astype(np.float32)
            for im, (entrada, r, izq, arr) in zip(seleccion, hilos.map(preparar, seleccion)):
                det, punt = decodificar(modelo.predict({"imagen": entrada, "texto": vector})["salida"], r, izq, arr)
                det, punt = det[:TOP_DETECCIONES], punt[:TOP_DETECCIONES]  # NMS ya las ordena por puntuación
                estado = im["estados"][objeto]
                etiquetas = etiquetar(det, im["cajas"].get(objeto, [])) if estado != "N" else [0] * len(punt)
                salida.append({"id": im["id"], "estado": estado,
                               "punt": [round(float(p), 4) for p in punt], "etiq": etiquetas})
            if not limite:
                ruta.write_text(json.dumps({"objeto": objeto, "variante": variante, "imagenes": salida}))
            print(f"[{n}/{len(objetos)}] {objeto:16s} {len(salida):4d} imágenes  {time.time() - t0:5.1f} s", flush=True)


# ---------------------------------------------------------------- fase 2: umbrales

def curvas(imagenes: list[dict]) -> dict:
    """Tasa de alarmas falsas, exhaustividad, errores de posición y precisión para cada t de REJILLA."""
    mejor = np.array([im["punt"][0] if im["punt"] else 0.0 for im in imagenes])
    etiqueta = np.array([im["etiq"][0] if im["etiq"] else 0 for im in imagenes])
    estado = np.array([im["estado"] for im in imagenes])
    neg, pos = estado == "N", estado != "N"
    supera = mejor[None, :] >= REJILLA[:, None]  # (rejilla, imágenes)
    alarmas = (supera & neg).sum(1)
    aciertos = (supera & pos & (etiqueta == 1)).sum(1)
    errores = (supera & (estado == "P") & (etiqueta == 0)).sum(1)
    # Positivas que cuentan: se excluyen solo las que a ese umbral caen en un iscrowd o son error
    # de posición de una imagen no exhaustiva (no se sabe si son error).
    excluidas = (supera & pos & ((etiqueta == -1) | ((estado == "p") & (etiqueta == 0)))).sum(1)
    n_pos_t = pos.sum() - excluidas
    with np.errstate(invalid="ignore", divide="ignore"):
        return {
            "n_pos": int(pos.sum()), "n_neg": int(neg.sum()),
            "tasa_alarmas": alarmas / max(neg.sum(), 1),
            "exhaustividad": np.where(n_pos_t > 0, aciertos / np.maximum(n_pos_t, 1), np.nan),
            "errores_posicion": errores / max((estado == "P").sum(), 1),
            "precision": np.where(aciertos + errores + alarmas > 0,
                                  aciertos / np.maximum(aciertos + errores + alarmas, 1), np.nan),
        }


def indice(t: float) -> int:
    return int(np.argmin(np.abs(REJILLA - t)))


def umbral_por_criterio(c: dict, alfa: float, suelo: float) -> float:
    validos = np.where((c["tasa_alarmas"] <= alfa) & (REJILLA >= suelo - 1e-9))[0]
    return float(REJILLA[validos[0]]) if len(validos) else float(REJILLA[-1])


def metricas(c: dict, t: float) -> dict:
    i = indice(t)
    return {k: (None if np.isnan(c[k][i]) else round(float(c[k][i]), 4))
            for k in ("tasa_alarmas", "exhaustividad", "errores_posicion", "precision")}


def analizar(objetos_csv: list, alfa: float, suelo: float, percentil: float) -> None:
    curvas_obj = {}
    for o in objetos_csv:
        ruta = CACHE / f"{o.id}.json"
        if ruta.exists():
            curvas_obj[o.id] = curvas(json.loads(ruta.read_text())["imagenes"])

    filas, calibrados = [], {}
    for o in objetos_csv:
        c = curvas_obj.get(o.id)
        if c is None:
            filas.append({"id": o.id, "origen": "sin_datos"})
        elif c["n_pos"] < MIN_POSITIVAS or c["n_neg"] < MIN_NEGATIVAS:
            filas.append({"id": o.id, "origen": "datos_insuficientes", "n_pos": c["n_pos"], "n_neg": c["n_neg"]})
        else:
            t = umbral_por_criterio(c, alfa, suelo)
            calibrados[o.id] = t
            filas.append({"id": o.id, "origen": "calibrado", "umbral": t, "n_pos": c["n_pos"],
                          "n_neg": c["n_neg"], **metricas(c, t)})
    if not calibrados:
        sys.exit("No hay objetos calibrados: falta la fase de inferencia.")
    por_defecto = float(REJILLA[indice(np.percentile(list(calibrados.values()), percentil))])
    for f in filas:
        if f["origen"] != "calibrado":
            f["umbral"] = por_defecto
            if f["id"] in curvas_obj:
                f.update(metricas(curvas_obj[f["id"]], por_defecto))

    # ¿Qué pasaría con el umbral por defecto en los objetos conocidos? (aproxima uno desconocido)
    con_defecto = [metricas(curvas_obj[i], por_defecto) for i in calibrados]
    # Alternativa de la PoC: un único umbral global, el menor con tasa media de alarmas ≤ α.
    tasa_media = np.mean([curvas_obj[i]["tasa_alarmas"] for i in calibrados], axis=0)
    global_unico = float(REJILLA[np.where((tasa_media <= alfa) & (REJILLA >= suelo - 1e-9))[0][0]])
    con_global = [metricas(curvas_obj[i], global_unico) for i in calibrados]
    propios = [f for f in filas if f["origen"] == "calibrado"]

    def media(lista, clave):
        valores = [m[clave] for m in lista if m[clave] is not None]
        return round(float(np.mean(valores)), 4) if valores else None

    def resumen(lista):
        return {k: media(lista, k) for k in ("tasa_alarmas", "exhaustividad", "errores_posicion", "precision")} | {
            "objetos_con_alarmas_por_encima_de_alfa": sum(1 for m in lista if m["tasa_alarmas"] > alfa + 1e-9)}

    valores = np.array(list(calibrados.values()))
    informe = {
        "criterio": {"alfa": alfa, "suelo": suelo, "percentil_por_defecto": percentil,
                     "min_positivas": MIN_POSITIVAS, "min_negativas": MIN_NEGATIVAS,
                     "max_positivas": MAX_POSITIVAS, "max_negativas": MAX_NEGATIVAS, "iou": IOU_ACIERTO},
        "objetos": len(objetos_csv), "calibrados": len(calibrados),
        "por_origen": {k: sum(1 for f in filas if f["origen"] == k)
                       for k in ("calibrado", "datos_insuficientes", "sin_datos")},
        "umbral_por_defecto": por_defecto,
        "umbrales_calibrados": {"minimo": float(valores.min()), "p25": float(np.percentile(valores, 25)),
                                "mediana": float(np.median(valores)), "p75": float(np.percentile(valores, 75)),
                                "maximo": float(valores.max()), "en_el_suelo": int((valores <= suelo + 1e-9).sum())},
        "comparacion": {
            "por_objeto": resumen(propios),
            "umbral_por_defecto_en_conocidos": resumen(con_defecto),
            f"global_unico_{global_unico}": resumen(con_global),
            "umbral_provisional_0.25": resumen([metricas(curvas_obj[i], 0.25) for i in calibrados]),
        },
        "umbral_global_unico": global_unico,
        "filas": filas,
        "curvas": {i: {"rejilla_desde": float(REJILLA[0]), "paso": 0.005,
                       **{k: [None if np.isnan(v) else round(float(v), 4) for v in c[k]]
                          for k in ("tasa_alarmas", "exhaustividad", "precision")}}
                   for i, c in curvas_obj.items()},
    }
    RESULTADOS.write_text(json.dumps(informe, indent=1, ensure_ascii=False))

    columnas = ["id", "umbral", "origen", "n_pos", "n_neg", "tasa_alarmas", "exhaustividad",
                "errores_posicion", "precision"]
    with UMBRALES.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=columnas, delimiter=";", extrasaction="ignore")
        w.writeheader()
        w.writerow({"id": ID_POR_DEFECTO, "umbral": por_defecto, "origen": f"percentil {percentil:g}"})
        for fila in filas:
            w.writerow({k: ("" if fila.get(k) is None else fila.get(k)) for k in columnas})

    print(f"{len(calibrados)} calibrados, umbral por defecto {por_defecto}, global único {global_unico}")
    for k, v in informe["comparacion"].items():
        print(f"  {k:36s} {v}")


def figura(ruta: Path, ejemplos: list[str]) -> None:
    """Figura para la memoria: distribución de los umbrales y curvas de tres objetos de ejemplo."""
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    informe = json.loads(RESULTADOS.read_text())
    nombres = {o.id: o.es[0] for o in diccionario.cargar()}
    calibrados = [f["umbral"] for f in informe["filas"] if f["origen"] == "calibrado"]
    defecto, alfa = informe["umbral_por_defecto"], informe["criterio"]["alfa"]
    plt.rcParams.update({"font.family": ["Calibri", "Helvetica", "DejaVu Sans"], "font.size": 10})
    fig, (a, b) = plt.subplots(1, 2, figsize=(16 / 2.54, 6.5 / 2.54), dpi=300)
    a.hist(calibrados, bins=np.arange(0.1, max(calibrados) + 0.05, 0.025), color="#4a6fa5", edgecolor="white")
    a.axvline(defecto, color="#c0504d", linestyle="--", linewidth=1)
    a.text(defecto, a.get_ylim()[1] * 0.92, f" por defecto {defecto:.3f}".replace(".", ","), color="#c0504d", fontsize=8)
    a.set_xlabel("Umbral calibrado")
    a.set_ylabel("Número de objetos")
    a.set_title(f"a) {len(calibrados)} objetos calibrados", fontsize=10)
    colores = ["#4a6fa5", "#9bbb59", "#f79646"]
    for objeto, color in zip(ejemplos, colores):
        c = informe["curvas"][objeto]
        t = np.round(c["rejilla_desde"] + c["paso"] * np.arange(len(c["tasa_alarmas"])), 3)
        exh = np.array([np.nan if v is None else v for v in c["exhaustividad"]])
        b.plot(t, c["tasa_alarmas"], color=color, linestyle="--", linewidth=1)
        b.plot(t, exh, color=color, linewidth=1.2, label=nombres[objeto])
        u = next(f["umbral"] for f in informe["filas"] if f["id"] == objeto)
        b.plot([u], [exh[indice(u)]], "o", color=color, markersize=4)
    b.axhline(alfa, color="grey", linewidth=0.6)
    b.set_xlim(0, 0.6)
    b.set_ylim(0, 1)
    b.set_xlabel("Umbral")
    b.set_ylabel("Proporción de imágenes")
    b.set_title("b) Exhaustividad (—) y alarmas falsas (--)", fontsize=10)
    b.legend(fontsize=8, frameon=False)
    for eje in (a, b):
        eje.spines[["top", "right"]].set_visible(False)
        eje.xaxis.set_major_formatter(matplotlib.ticker.FuncFormatter(lambda v, _: f"{v:g}".replace(".", ",")))
    b.yaxis.set_major_formatter(matplotlib.ticker.FuncFormatter(lambda v, _: f"{v:g}".replace(".", ",")))
    fig.tight_layout()
    ruta.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(ruta)
    fig.savefig(ruta.with_suffix(".pdf"))
    print(f"Figura: {ruta}")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--alfa", type=float, default=0.02, help="tasa máxima de alarmas falsas por fotograma")
    parser.add_argument("--suelo", type=float, default=0.10, help="umbral mínimo")
    parser.add_argument("--percentil", type=float, default=75, help="percentil de los calibrados = umbral por defecto")
    parser.add_argument("--variante", default="pal8")
    parser.add_argument("--solo-analisis", action="store_true")
    parser.add_argument("--objetos", nargs="+", help="solo estos ids (prueba)")
    parser.add_argument("--figura", type=Path, help="ruta del PNG para la memoria (también escribe el PDF)")
    parser.add_argument("--ejemplos", nargs=3, default=["raton", "gafas", "llaves"])
    parser.add_argument("--limite", type=int, help="imágenes por objeto, sin guardar caché (prueba rápida)")
    args = parser.parse_args()

    objetos_csv = diccionario.cargar()
    if not args.solo_analisis:
        consultas = {e["id"]: np.array(e["vector"]) for e in json.loads(CONSULTAS.read_text())}
        datos = json.loads(ANOTACIONES.read_text())
        con_datos = set(datos["objetos"])
        objetos = [o.id for o in objetos_csv if o.id in con_datos and (not args.objetos or o.id in args.objetos)]
        inferir(objetos, consultas, datos["imagenes"], args.variante, args.limite)
    if not args.limite:
        analizar(objetos_csv, args.alfa, args.suelo, args.percentil)
    if args.figura:
        figura(args.figura, args.ejemplos)


if __name__ == "__main__":
    main()
