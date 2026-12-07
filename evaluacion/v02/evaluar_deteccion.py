# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Evaluación de la detección (V02) con datos que no se usaron para calibrar.

Dos conjuntos, el mismo detector que lleva la app (YOLOE-26 L pal8 en Core ML) y los vectores y
umbrales de `consultas.json`:

  1. COCO/LVIS, partición de evaluación (--diccionario completo): imágenes sueltas con positivas (P,
     p) y negativas verificadas (N). Mide, por objeto, exhaustividad, alarmas falsas y errores de
     posición con el umbral calibrado, con el de localización (1,5 ×) y con un umbral común, y
     comprueba si el criterio de calibración (≤ 2 % de alarmas) se mantiene fuera de la partición
     con la que se fijó.
  2. ORBIT (Massiceti et al., 2021): vídeos grabados por personas ciegas o con baja visión, con una
     caja por fotograma. Además de las tasas por fotograma, se reproduce sobre cada vídeo el filtro
     temporal de la app (localizar: 1,5 × umbral en 5 de 8 fotogramas; seguir: umbral en 3 de 5) para
     medir en cuántos vídeos se localiza el objeto, cuánto tarda y cuántas veces se localiza otra cosa.

Como la app, de cada imagen se toma la detección de mayor puntuación. No hay profundidad en estos
datos: el filtro de tamaño con LiDAR (RF-16 a) no se evalúa aquí.

Fases (la inferencia se guarda en evaluacion/v02/cache y se reanuda):
  poc/.venv/bin/python evaluacion/v02/evaluar_deteccion.py            # ~1 h en un Mac M5
  poc/.venv/bin/python evaluacion/v02/evaluar_deteccion.py --solo-analisis
"""
from __future__ import annotations

import argparse
import csv
import json
import random
import statistics
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np

DIR = Path(__file__).resolve().parent
RAIZ = DIR.parents[1]
COCO = RAIZ / "datos" / "coco_lvis"
ORBIT = RAIZ / "datos" / "orbit"
CONSULTAS = RAIZ / "app" / "BuscaObjetos" / "Generado" / "consultas.json"
MODELO = RAIZ / "modelos" / "coreml" / "yoloe-26l-pal8.mlpackage"
CACHE = DIR / "cache"
RESULTADOS = DIR / "resultados"

IMGSZ = 640
IOU_ACIERTO = 0.5
MAX_POSITIVAS, MAX_NEGATIVAS = 400, 600
MIN_POSITIVAS, MIN_NEGATIVAS = 20, 100
FACTOR_INICIO = 1.5
INICIO, SEGUIMIENTO = (5, 8), (3, 5)
UMBRAL_COMUN = 0.25
FPS_ORBIT = 30


# ---------------------------------------------------------------- inferencia

def letterbox(img):
    from PIL import Image
    w, h = img.size
    r = min(IMGSZ / w, IMGSZ / h)
    nw, nh = round(w * r), round(h * r)
    izq, arr = round((IMGSZ - nw) / 2 - 0.1), round((IMGSZ - nh) / 2 - 0.1)
    lienzo = Image.new("RGB", (IMGSZ, IMGSZ), (114, 114, 114))
    lienzo.paste(img.resize((nw, nh), Image.BILINEAR), (izq, arr))
    return lienzo, r, izq, arr


def mejor_deteccion(salida, r, izq, arr):
    """Caja (x1, y1, x2, y2 en píxeles de la imagen original) y puntuación de la mejor detección."""
    s = np.asarray(salida, dtype=np.float32)[0]  # (5, 8400): cx, cy, w, h, puntuación
    i = int(np.argmax(s[4]))
    cx, cy, w, h, p = s[:, i]
    caja = np.array([(cx - w / 2 - izq) / r, (cy - h / 2 - arr) / r, (cx + w / 2 - izq) / r, (cy + h / 2 - arr) / r])
    return caja, float(p)


def iou(caja, gt):
    """IoU de una caja con cada fila de gt (x1, y1, x2, y2)."""
    gt = np.asarray(gt, dtype=float).reshape(-1, 4)
    x1, y1 = np.maximum(caja[0], gt[:, 0]), np.maximum(caja[1], gt[:, 1])
    x2, y2 = np.minimum(caja[2], gt[:, 2]), np.minimum(caja[3], gt[:, 3])
    inter = np.clip(x2 - x1, 0, None) * np.clip(y2 - y1, 0, None)
    area = (caja[2] - caja[0]) * (caja[3] - caja[1]) + (gt[:, 2] - gt[:, 0]) * (gt[:, 3] - gt[:, 1]) - inter
    return inter / np.maximum(area, 1e-9)


def etiqueta_coco(caja, cajas):
    """1 si coincide con una caja válida, -1 si solo con una iscrowd, 0 si con ninguna."""
    c = np.array(cajas, dtype=float).reshape(-1, 5)
    if not len(c):
        return 0
    solape = iou(caja, np.c_[c[:, 0], c[:, 1], c[:, 0] + c[:, 2], c[:, 1] + c[:, 3]]) >= IOU_ACIERTO
    ignorar = c[:, 4].astype(bool)
    return 1 if np.any(solape & ~ignorar) else -1 if np.any(solape & ignorar) else 0


def seleccionar(imagenes, objeto):
    """Mismo muestreo determinista que la calibración, sobre la partición de evaluación."""
    rng = random.Random(f"2026-{objeto}")
    grupos = [sorted((im for im in imagenes if im["estados"].get(objeto) == e), key=lambda im: im["id"]) for e in "PpN"]
    for g in grupos:
        rng.shuffle(g)
    return (grupos[0] + grupos[1])[:MAX_POSITIVAS] + grupos[2][:MAX_NEGATIVAS]


def cargar_modelo():
    import coremltools as ct
    return ct.models.MLModel(str(MODELO), compute_units=ct.ComputeUnit.ALL)


def inferir_coco(modelo, vectores, objetos, imagenes, limite):
    from PIL import Image
    destino = CACHE / "coco_lvis"
    destino.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(6) as hilos:
        for n, objeto in enumerate(objetos, 1):
            ruta = destino / f"{objeto}.json"
            if ruta.exists() and not limite:
                continue
            seleccion = seleccionar(imagenes, objeto)
            if limite:
                seleccion = seleccion[: limite // 2] + seleccion[-(limite - limite // 2):]
            t0, salida = time.time(), []
            vector = vectores[objeto].reshape(1, 1, -1).astype(np.float32)
            preparar = lambda im: letterbox(Image.open(COCO / "imagenes" / im["ruta"]).convert("RGB"))  # noqa: E731
            for im, (entrada, r, izq, arr) in zip(seleccion, hilos.map(preparar, seleccion)):
                caja, p = mejor_deteccion(modelo.predict({"imagen": entrada, "texto": vector})["salida"], r, izq, arr)
                estado = im["estados"][objeto]
                salida.append({"id": im["id"], "estado": estado, "punt": round(p, 4),
                               "etiq": etiqueta_coco(caja, im["cajas"].get(objeto, [])) if estado != "N" else 0})
            if not limite:
                ruta.write_text(json.dumps({"objeto": objeto, "imagenes": salida}))
            print(f"[coco {n}/{len(objetos)}] {objeto:18s} {len(salida):4d} imágenes {time.time() - t0:5.1f} s", flush=True)


def videos_de_orbit(nombre_a_id):
    """Vídeos del manifiesto con el id del diccionario, la carpeta de fotogramas y sus anotaciones."""
    carpetas = {p.name: p for p in (ORBIT / "fotogramas").glob("*/*/*/clutter/*")}
    videos = []
    with (ORBIT / "manifiesto_orbit.csv").open(encoding="utf-8") as f:
        for fila in csv.DictReader(f):
            objeto = nombre_a_id.get(fila["entrada_diccionario"])
            carpeta = carpetas.get(fila["video"])
            anot = ORBIT / "anotaciones" / fila["particion"] / f"{fila['video']}.json"
            if objeto and carpeta and anot.exists():
                videos.append({"video": fila["video"], "objeto": objeto, "usuario": fila["usuario"],
                               "carpeta": carpeta, "anotaciones": anot})
    return videos


def inferir_orbit(modelo, vectores, videos, limite):
    from PIL import Image
    destino = CACHE / "orbit"
    destino.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(6) as hilos:
        for n, v in enumerate(videos[:limite] if limite else videos, 1):
            ruta = destino / f"{v['video']}.json"
            if ruta.exists():
                continue
            anot = json.loads(v["anotaciones"].read_text())
            fotogramas = sorted(p for p in v["carpeta"].glob("*.jpg") if p.name in anot)
            vector = vectores[v["objeto"]].reshape(1, 1, -1).astype(np.float32)
            t0, salida = time.time(), []
            preparar = lambda p: letterbox(Image.open(p).convert("RGB"))  # noqa: E731
            for p, (entrada, r, izq, arr) in zip(fotogramas, hilos.map(preparar, fotogramas)):
                caja, punt = mejor_deteccion(modelo.predict({"imagen": entrada, "texto": vector})["salida"], r, izq, arr)
                gt = anot[p.name].get("object_bounding_box")
                presente = gt is not None and not anot[p.name].get("object_not_present_issue")
                acierto = False
                if presente:
                    acierto = bool(iou(caja, [[gt["x"], gt["y"], gt["x"] + gt["w"], gt["y"] + gt["h"]]])[0] >= IOU_ACIERTO)
                salida.append([round(punt, 4), int(presente), int(acierto)])
            ruta.write_text(json.dumps({"video": v["video"], "objeto": v["objeto"], "usuario": v["usuario"],
                                        "fotogramas": salida}))
            print(f"[orbit {n}/{len(videos)}] {v['objeto']:14s} {len(salida):4d} fotogramas {time.time() - t0:5.1f} s", flush=True)


# ---------------------------------------------------------------- análisis

def tasas_coco(imagenes, t):
    """Exhaustividad, alarmas falsas y errores de posición por imagen con el umbral t."""
    pos = [im for im in imagenes if im["estado"] != "N"]
    neg = [im for im in imagenes if im["estado"] == "N"]
    exhaustivas = [im for im in pos if im["estado"] == "P"]
    return {
        "n_pos": len(pos), "n_neg": len(neg),
        "exhaustividad": sum(im["punt"] >= t and im["etiq"] == 1 for im in pos) / len(pos) if pos else None,
        "alarmas": sum(im["punt"] >= t for im in neg) / len(neg) if neg else None,
        "errores_posicion": (sum(im["punt"] >= t and im["etiq"] == 0 for im in exhaustivas) / len(exhaustivas)
                             if exhaustivas else None),
    }


class KdeN:
    def __init__(self, minimo, ventana):
        self.minimo, self.ventana, self.historia = minimo, ventana, []

    def registrar(self, acierto):
        self.historia = (self.historia + [bool(acierto)])[-self.ventana:]
        return sum(self.historia) >= self.minimo

    @property
    def algun_acierto(self):
        return any(self.historia)


def simular_filtro(fotogramas, umbral, factor=FACTOR_INICIO, inicio=INICIO, seguimiento=SEGUIMIENTO):
    """Reproduce FiltroDeDetecciones (sin tamaño ni sitios descartados) sobre un vídeo.

    fotogramas: [puntuación, presente, acierto]. Devuelve, por fotograma, None si no hay detección
    confirmada, True si la confirmada está sobre el objeto y False si está en otro sitio.
    """
    ini, seg, localizado, salida = KdeN(*inicio), KdeN(*seguimiento), False, []
    for punt, _, acierto in fotogramas:
        elegido = punt >= (umbral if localizado else umbral * factor)
        if localizado:
            confirmada = seg.registrar(elegido)
            if not seg.algun_acierto:
                localizado, ini = False, KdeN(*inicio)
        else:
            confirmada = ini.registrar(elegido)
            if confirmada:
                localizado, seg = True, KdeN(*seguimiento)
                for _ in range(seguimiento[0]):
                    seg.registrar(True)
        salida.append(bool(acierto) if confirmada and elegido else None)
    return salida


def resumen_video(fotogramas, umbral, **filtro):
    """Tasas por fotograma y resultado del filtro temporal en un vídeo de ORBIT."""
    presentes = [f for f in fotogramas if f[1]]
    ausentes = [f for f in fotogramas if not f[1]]
    confirmadas = simular_filtro(fotogramas, umbral, **filtro)
    primera = next((i for i, c in enumerate(confirmadas) if c is not None), None)
    primera_buena = next((i for i, c in enumerate(confirmadas) if c), None)
    primer_presente = next((i for i, f in enumerate(fotogramas) if f[1]), None)
    return {
        "fotogramas": len(fotogramas), "presentes": len(presentes), "ausentes": len(ausentes),
        "aciertos": sum(f[0] >= umbral and f[2] for f in presentes),
        "errores_posicion": sum(f[0] >= umbral and not f[2] for f in presentes),
        "alarmas": sum(f[0] >= umbral for f in ausentes),
        "confirmados_bien": sum(c is True for c in confirmadas),
        "confirmados_mal": sum(c is False for c in confirmadas),
        "localizado": primera_buena is not None,
        "primera_localizacion_erronea": primera is not None and confirmadas[primera] is False,
        # Segundos desde que el objeto entra en la imagen hasta la primera localización correcta.
        "segundos_hasta_localizar": ((primera_buena - primer_presente) / FPS_ORBIT
                                     if primera_buena is not None and primer_presente is not None else None),
    }


def media(valores):
    valores = [v for v in valores if v is not None]
    return statistics.mean(valores) if valores else None


def analizar(consultas):
    umbral = {c["id"]: c["umbral"] for c in consultas}
    nombre = {c["id"]: c["es"][0] for c in consultas}
    resultado = {"coco_lvis": {}, "orbit": {}}

    # --- COCO/LVIS
    por_objeto = {}
    for ruta in sorted((CACHE / "coco_lvis").glob("*.json")):
        d = json.loads(ruta.read_text())
        ims = d["imagenes"]
        base = tasas_coco(ims, umbral[d["objeto"]])
        if base["n_pos"] < MIN_POSITIVAS or base["n_neg"] < MIN_NEGATIVAS:
            continue
        por_objeto[d["objeto"]] = {
            "nombre": nombre[d["objeto"]], "umbral": umbral[d["objeto"]],
            "calibrado": base,
            "localizacion": tasas_coco(ims, umbral[d["objeto"]] * FACTOR_INICIO),
            "comun": tasas_coco(ims, UMBRAL_COMUN),
        }
    resumen = {}
    for clave in ("calibrado", "localizacion", "comun"):
        filas = [o[clave] for o in por_objeto.values()]
        resumen[clave] = {m: media(f[m] for f in filas) for m in ("exhaustividad", "alarmas", "errores_posicion")}
        resumen[clave]["objetos_con_alarmas_sobre_2"] = sum((f["alarmas"] or 0) > 0.02 for f in filas)
    resultado["coco_lvis"] = {"objetos": por_objeto, "resumen": resumen, "n_objetos": len(por_objeto),
                              "imagenes": sum(o["calibrado"]["n_pos"] + o["calibrado"]["n_neg"] for o in por_objeto.values())}

    # --- ORBIT
    videos = [json.loads(r.read_text()) for r in sorted((CACHE / "orbit").glob("*.json"))]
    por_objeto = {}
    for v in videos:
        r = resumen_video(v["fotogramas"], umbral[v["objeto"]])
        r["usuario"] = v["usuario"]
        por_objeto.setdefault(v["objeto"], []).append(r)

    def agregado(lista):
        suma = lambda k: sum(r[k] for r in lista)  # noqa: E731
        tiempos = sorted(r["segundos_hasta_localizar"] for r in lista if r["segundos_hasta_localizar"] is not None)
        con_objeto = [r for r in lista if r["presentes"]]
        return {
            "videos": len(lista), "personas": len({r["usuario"] for r in lista}), "fotogramas": suma("fotogramas"),
            "exhaustividad_fotograma": suma("aciertos") / suma("presentes") if suma("presentes") else None,
            "errores_posicion_fotograma": suma("errores_posicion") / suma("presentes") if suma("presentes") else None,
            "alarmas_fotograma": suma("alarmas") / suma("ausentes") if suma("ausentes") else None,
            "fotogramas_ausentes": suma("ausentes"),
            "exhaustividad_confirmada": suma("confirmados_bien") / suma("presentes") if suma("presentes") else None,
            "confirmados_en_otro_sitio": suma("confirmados_mal") / suma("fotogramas") if suma("fotogramas") else None,
            "videos_localizados": sum(r["localizado"] for r in con_objeto) / len(con_objeto) if con_objeto else None,
            "videos_primera_erronea": (sum(r["primera_localizacion_erronea"] for r in con_objeto) / len(con_objeto)
                                       if con_objeto else None),
            "mediana_segundos_hasta_localizar": statistics.median(tiempos) if tiempos else None,
        }

    resultado["orbit"] = {
        "objetos": {o: dict(agregado(l), nombre=nombre[o], umbral=umbral[o]) for o, l in sorted(por_objeto.items())},
        "total": agregado([r for l in por_objeto.values() for r in l]),
    }
    RESULTADOS.mkdir(parents=True, exist_ok=True)
    (RESULTADOS / "deteccion.json").write_text(json.dumps(resultado, indent=1, ensure_ascii=False))
    (RESULTADOS / "resultados.md").write_text(informe(resultado), encoding="utf-8")
    return resultado


def n(v, d=2, pct=False):
    if v is None:
        return "n/d"
    return (f"{v * 100:.{d}f} %" if pct else f"{v:.{d}f}").replace(".", ",")


def informe(r):
    c, o = r["coco_lvis"], r["orbit"]
    L = ["# Resultados de la evaluación de la detección (V02)", "",
         "Generado por `evaluar_deteccion.py`; no editar a mano. Detector de la app (YOLOE-26 L pal8, Core ML) con los "
         "vectores y umbrales de `consultas.json`; de cada imagen se toma la detección de mayor puntuación.", "",
         "## COCO/LVIS, partición de evaluación", "",
         f"{c['n_objetos']} objetos con al menos {MIN_POSITIVAS} positivas y {MIN_NEGATIVAS} negativas; "
         f"{c['imagenes']} inferencias. Medias por objeto.", "",
         "| Umbral | Exhaustividad | Alarmas falsas | Errores de posición | Objetos con alarmas > 2 % |",
         "|---|--:|--:|--:|--:|"]
    for clave, texto in (("calibrado", "Calibrado por objeto (seguimiento)"),
                         ("localizacion", f"{FACTOR_INICIO:g} × calibrado (localización)".replace(".", ",")),
                         ("comun", f"Común de {UMBRAL_COMUN:g}".replace(".", ","))):
        f = c["resumen"][clave]
        L.append(f"| {texto} | {n(f['exhaustividad'], 3)} | {n(f['alarmas'], 1, True)} | {n(f['errores_posicion'], 1, True)} | "
                 f"{f['objetos_con_alarmas_sobre_2']} |")
    orden = sorted(c["objetos"].values(), key=lambda x: x["calibrado"]["exhaustividad"] or 0)
    L += ["", "Objetos con menor y mayor exhaustividad (umbral calibrado):", "",
          "| Objeto | Umbral | Positivas | Exhaustividad | Alarmas falsas | Errores de posición |", "|---|--:|--:|--:|--:|--:|"]
    for x in orden[:10] + orden[-10:]:
        k = x["calibrado"]
        L.append(f"| {x['nombre']} | {n(x['umbral'], 3)} | {k['n_pos']} | {n(k['exhaustividad'])} | {n(k['alarmas'], 1, True)} | "
                 f"{n(k['errores_posicion'], 1, True)} |")
    t = o["total"]
    L += ["", "## ORBIT (vídeos de personas ciegas o con baja visión)", "",
          f"{t['videos']} vídeos de {t['personas']} personas, {t['fotogramas']} fotogramas "
          f"({t['fotogramas_ausentes']} sin el objeto en la imagen). «Confirmada» aplica el filtro temporal de la app "
          f"(localizar: {FACTOR_INICIO:g} × umbral en {INICIO[0]} de {INICIO[1]}; seguir: umbral en {SEGUIMIENTO[0]} de "
          f"{SEGUIMIENTO[1]}).".replace("1.5", "1,5"), "",
          "| Objeto | Vídeos | Personas | Umbral | Exhaustividad por fotograma | Errores de posición | Exhaustividad confirmada | "
          "Confirmada en otro sitio | Vídeos localizados | Primera localización errónea | Mediana hasta localizar (s) |",
          "|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|"]
    for x in sorted(o["objetos"].values(), key=lambda x: -x["videos"]) + [dict(t, nombre="**Total**", umbral=None)]:
        L.append(f"| {x['nombre']} | {x['videos']} | {x['personas']} | {n(x['umbral'], 3)} | {n(x['exhaustividad_fotograma'])} | "
                 f"{n(x['errores_posicion_fotograma'], 1, True)} | {n(x['exhaustividad_confirmada'])} | "
                 f"{n(x['confirmados_en_otro_sitio'], 1, True)} | {n(x['videos_localizados'], 0, True)} | "
                 f"{n(x['videos_primera_erronea'], 0, True)} | {n(x['mediana_segundos_hasta_localizar'], 1)} |")
    L += ["", f"Alarmas falsas en los fotogramas sin el objeto: {n(t['alarmas_fotograma'], 1, True)}."]
    return "\n".join(L) + "\n"


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("--solo-analisis", action="store_true")
    p.add_argument("--solo", choices=["coco", "orbit"])
    p.add_argument("--limite", type=int, help="prueba rápida: imágenes por objeto (sin caché) o número de vídeos")
    args = p.parse_args()
    consultas = json.loads(CONSULTAS.read_text())
    if not args.solo_analisis:
        vectores = {c["id"]: np.array(c["vector"]) for c in consultas}
        modelo = cargar_modelo()
        if args.solo != "orbit":
            datos = json.loads((COCO / "anotaciones" / "completo" / "evaluacion.json").read_text())
            objetos = [c["id"] for c in consultas if c["id"] in set(datos["objetos"])]
            inferir_coco(modelo, vectores, objetos, datos["imagenes"], args.limite)
        if args.solo != "coco":
            nombre_a_id = {nombre: c["id"] for c in consultas for nombre in c["es"]}
            inferir_orbit(modelo, vectores, videos_de_orbit(nombre_a_id), args.limite)
    if not args.limite:
        r = analizar(consultas)
        print(f"COCO/LVIS: {r['coco_lvis']['n_objetos']} objetos · ORBIT: {r['orbit']['total']['videos']} vídeos → "
              f"{RESULTADOS / 'resultados.md'}")


if __name__ == "__main__":
    main()
