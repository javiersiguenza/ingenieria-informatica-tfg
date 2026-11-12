# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Prepara el subconjunto de COCO 2017 + LVIS v1 con los objetos del diccionario (tareas T01 y D04).

Para calibrar el umbral de cada objeto (D04) y evaluar el detector (V02) hacen falta imágenes en
las que se sepa con certeza si el objeto está (con su caja) o si NO está. Ninguna se etiqueta a
mano: se reutilizan las anotaciones públicas de COCO (Lin et al., 2014) y LVIS (Gupta et al.,
2019), ambas CC BY 4.0. LVIS reanota las mismas imágenes de COCO con 1203 categorías, entre ellas
las que COCO no tiene (gafas, llaves, cartera, zapato, auriculares, cojín).

Reglas de etiquetado por objeto e imagen (estado):
  P  positivo exhaustivo: hay cajas y están anotadas todas las instancias.
  p  positivo no exhaustivo (LVIS `not_exhaustive_category_ids`): sirve para medir exhaustividad
     sobre las cajas anotadas, pero no para contar falsos positivos.
  N  negativo verificado: el objeto no está en la imagen.
  (vacío) desconocido: no se usa para ese objeto.
- Objetos con categoría en COCO (mando, móvil, libro, taza, botella, mochila, portátil, ratón,
  silla): manda COCO, que está anotado de forma exhaustiva en todas las imágenes. Las cajas
  `iscrowd` se marcan para ignorarlas en la evaluación.
- Objetos solo en LVIS: LVIS es "federado": cada categoría solo está verificada en una parte de
  las imágenes. Positivo si hay cajas de alguna de sus categorías; negativo solo si la categoría
  principal está en `neg_category_ids` de la imagen y no hay cajas de sus categorías ni de las
  "relacionadas" (p. ej. almohada para cojín), que son ambiguas y no cuentan ni a favor ni en contra.

Particiones sin solapamiento de imágenes:
  evaluacion  = imágenes de LVIS val (incluye casi todo COCO val2017)        → V02 / T03
  calibracion = resto de imágenes de COCO 2017 (train2017 y las de val2017 que no están en LVIS)
                → D04

Las imágenes NO se versionan (términos de Flickr, cada una con su licencia): se descargan de
images.cocodataset.org a `imagenes/` (ignorado). Se versionan este script, el README y el manifiesto
`manifiesto_coco_lvis.csv` (estado por imagen y objeto, sin cajas). Las cajas se escriben en
`anotaciones/<particion>.json` (ignorado, se regenera).

Solo usa la biblioteca estándar (Python ≥ 3.9). El JSON de LVIS train ocupa 1,1 GB y con
`json.load` necesitaría unos 8 GB de RAM; se lee en flujo, objeto a objeto, descartando las máscaras.

Dos diccionarios (--diccionario):
  t01       los 17 objetos de la prueba de concepto (T01). Salida: anotaciones/<particion>.json y
            manifiesto_coco_lvis.csv. Es la que usaron T03, D02 y D03: se conserva tal cual para que
            sus resultados se puedan reproducir.
  completo  los 145 objetos de modelos/diccionario/objetos.csv (D03), con su `id` como clave
            (D04 y V02). Salida: anotaciones/completo/<particion>.json y
            manifiesto_coco_lvis_completo.csv (solo la lista de imágenes: con 145 columnas el CSV
            de estados pesaría decenas de MB; los estados se regeneran de forma determinista).

Uso:
    python3 datos/coco_lvis/preparar_coco_lvis.py --diccionario completo --simular   # sin imágenes
    python3 datos/coco_lvis/preparar_coco_lvis.py --diccionario completo             # descarga (reanudable)
"""

from __future__ import annotations

import argparse
import csv
import sys
import hashlib
import io
import json
import random
import time
import urllib.error
import urllib.request
import zipfile
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

DIR = Path(__file__).resolve().parent
FUENTES = DIR / "fuentes"
IMAGENES = DIR / "imagenes"
ANOTACIONES = DIR / "anotaciones"
MANIFIESTO = DIR / "manifiesto_coco_lvis.csv"

# (URL, tamaño en bytes, SHA-256) comprobados el 2026-11-11.
ZIPS = {
    "coco": ("http://images.cocodataset.org/annotations/annotations_trainval2017.zip", 252907541,
             "113a836d90195ee1f884e704da6304dfaaecff1f023f49b6ca93c4aaae470268"),
    "lvis_train": ("https://dl.fbaipublicfiles.com/LVIS/lvis_v1_train.json.zip", 350264821,
                   "334a4caa374030a7817cf050364525e910f7960f9b6968cef47cffbf3893f8ba"),
    "lvis_val": ("https://dl.fbaipublicfiles.com/LVIS/lvis_v1_val.json.zip", 64026968,
                 "5cae9a3c79aadb667550c2b5dcf7f4d86e059a41ec91ef690225b667e28e9ba5"),
}

# Entrada del diccionario (poc/scripts/05_vectores_consultas.py) -> categorías.
#   coco: nombres de COCO (si existe, COCO decide presencia/ausencia)
#   lvis: ids LVIS que cuentan como el objeto (el primero es la categoría principal)
#   rel:  ids LVIS relacionados/ambiguos: ni positivos ni negativos
DICCIONARIO_T01 = {
    "gafas":             {"coco": [], "lvis": [995], "rel": [1035, 98]},       # spectacles | sunglasses, binoculars
    "gafas negras":      {"coco": [], "lvis": [995], "rel": [1035, 98]},       # sin color: ver README (RF-15)
    "gafas de sol":      {"coco": [], "lvis": [1035], "rel": [995]},
    "llaves":            {"coco": [], "lvis": [605], "rel": [606]},            # key | keycard
    "mando a distancia": {"coco": ["remote"], "lvis": [881], "rel": []},
    "móvil":             {"coco": ["cell phone"], "lvis": [230], "rel": [1072]},
    "cartera":           {"coco": [], "lvis": [1156], "rel": [35]},            # wallet | handbag (purse)
    "libro":             {"coco": ["book"], "lvis": [127, 542, 758], "rel": [724, 129]},
    "taza":              {"coco": ["cup"], "lvis": [708, 344, 1068], "rel": [377, 498]},
    "botella":           {"coco": ["bottle"], "lvis": [133, 83, 1162, 1188, 1082], "rel": []},
    "mochila":           {"coco": ["backpack"], "lvis": [34], "rel": [35]},
    "zapato":            {"coco": [], "lvis": [948, 911, 132, 973], "rel": [965, 17]},
    "auriculares":       {"coco": [], "lvis": [409, 551], "rel": []},          # earphone, headset
    "portátil":          {"coco": ["laptop"], "lvis": [631], "rel": []},
    "ratón":             {"coco": ["mouse"], "lvis": [705], "rel": []},
    "silla":             {"coco": ["chair"], "lvis": [232, 19, 464, 889, 358, 878, 558], "rel": [1179]},
    "cojín":             {"coco": [], "lvis": [351], "rel": [804]},            # cushion | pillow
}
DICCIONARIO = DICCIONARIO_T01
OBJETOS = list(DICCIONARIO)


def diccionario_completo() -> dict[str, dict]:
    """Los objetos de objetos.csv con el mismo formato que DICCIONARIO_T01. Los que no tienen
    categoría en COCO ni en LVIS (lupa, tableta…) se omiten: no hay con qué etiquetarlos."""
    sys.path.insert(0, str(DIR.parent.parent / "modelos" / "diccionario"))
    import diccionario  # noqa: E402  (solo biblioteca estándar)
    return {o.id: {"coco": [o.coco] if o.coco else [], "lvis": o.lvis, "rel": o.lvis_rel}
            for o in diccionario.cargar() if o.coco or o.lvis}


def configurar(nombre: str) -> None:
    """Fija el diccionario y las rutas de salida (variables de módulo que usan las funciones)."""
    global DICCIONARIO, OBJETOS, ANOTACIONES, MANIFIESTO
    if nombre == "completo":
        DICCIONARIO = diccionario_completo()
        ANOTACIONES = DIR / "anotaciones" / "completo"
        MANIFIESTO = DIR / "manifiesto_coco_lvis_completo.csv"
    OBJETOS = list(DICCIONARIO)


# ---------------------------------------------------------------- descarga de anotaciones

def sha256(ruta: Path) -> str:
    h = hashlib.sha256()
    with ruta.open("rb") as f:
        for bloque in iter(lambda: f.read(1 << 20), b""):
            h.update(bloque)
    return h.hexdigest()


def descargar_anotaciones(fijar_hash: bool) -> None:
    FUENTES.mkdir(parents=True, exist_ok=True)
    for nombre, (url, tamano, esperado) in ZIPS.items():
        destino = FUENTES / url.rsplit("/", 1)[1]
        if not destino.exists() or destino.stat().st_size != tamano:
            print(f"Descargando {url} ({tamano / 1e6:.0f} MB)…")
            urllib.request.urlretrieve(url, destino)
        obtenido = sha256(destino)
        if obtenido != esperado:
            if fijar_hash:
                print(f"  {nombre}: SHA-256 {obtenido}")
            else:
                raise SystemExit(f"{destino.name}: SHA-256 {obtenido} ≠ {esperado}. "
                                 "¿Han cambiado las anotaciones? Revisar y usar --fijar-hash.")


# ---------------------------------------------------------------- lectura en flujo del JSON

def _saltar_blancos(texto: str, i: int) -> int:
    while texto[i] in " \t\r\n":
        i += 1
    return i


def leer_en_flujo(texto: str, filtro_anotacion):
    """Devuelve {clave: valor} del objeto JSON de primer nivel; la lista `annotations` se recorre
    elemento a elemento y solo se conservan los que devuelve `filtro_anotacion` (no None)."""
    dec = json.JSONDecoder()
    resultado = {}
    i = _saltar_blancos(texto, 0)
    assert texto[i] == "{"
    i += 1
    while True:
        i = _saltar_blancos(texto, i)
        if texto[i] == "}":
            return resultado
        if texto[i] == ",":
            i = _saltar_blancos(texto, i + 1)
        clave, i = dec.raw_decode(texto, i)
        i = _saltar_blancos(texto, i)
        assert texto[i] == ":"
        i = _saltar_blancos(texto, i + 1)
        if clave != "annotations":
            resultado[clave], i = dec.raw_decode(texto, i)
            continue
        assert texto[i] == "["
        i += 1
        conservadas = []
        while True:
            i = _saltar_blancos(texto, i)
            if texto[i] == "]":
                i += 1
                break
            if texto[i] == ",":
                i = _saltar_blancos(texto, i + 1)
            ann, i = dec.raw_decode(texto, i)
            ann.pop("segmentation", None)
            r = filtro_anotacion(ann)
            if r is not None:
                conservadas.append(r)
        resultado[clave] = conservadas


def abrir_json(zip_ruta: Path, miembro: str | None, filtro):
    with zipfile.ZipFile(zip_ruta) as z:
        nombre = miembro or z.namelist()[0]
        texto = z.read(nombre).decode("utf-8")
    datos = leer_en_flujo(texto, filtro)
    del texto
    return datos


# ---------------------------------------------------------------- etiquetado

def cargar() -> tuple[dict, dict, dict, dict, dict]:
    """Devuelve imagenes {id: info}, cajas_coco {id: [(cat, bbox, crowd)]},
    cajas_lvis {id: [(cat, bbox)]}, lvis_img {id: (split, neg, not_exh)}, licencias."""
    imagenes: dict[int, dict] = {}
    cajas_coco: dict[int, list] = defaultdict(list)
    cajas_lvis: dict[int, list] = defaultdict(list)
    lvis_img: dict[int, tuple] = {}

    coco_zip = FUENTES / "annotations_trainval2017.zip"
    nombres_coco = {n for d in DICCIONARIO.values() for n in d["coco"]}
    for split in ("train2017", "val2017"):
        print(f"Leyendo COCO {split}…")
        d = abrir_json(coco_zip, f"annotations/instances_{split}.json",
                       lambda a: (a["image_id"], a["category_id"], a["bbox"], a["iscrowd"]))
        cats = {c["id"]: c["name"] for c in d["categories"]}
        for im in d["images"]:
            imagenes[im["id"]] = {"fichero": im["file_name"], "origen": split, "ancho": im["width"],
                                  "alto": im["height"], "licencia": im["license"]}
        for img, cat, bbox, crowd in d["annotations"]:
            if cats[cat] in nombres_coco:
                cajas_coco[img].append((cats[cat], bbox, crowd))
        licencias = {l["id"]: l["name"] for l in d["licenses"]}

    ids_lvis = {i for dd in DICCIONARIO.values() for i in dd["lvis"] + dd["rel"]}
    for split, clave in (("train", "lvis_train"), ("val", "lvis_val")):
        print(f"Leyendo LVIS {split}…")
        zip_ruta = FUENTES / ZIPS[clave][0].rsplit("/", 1)[1]
        d = abrir_json(zip_ruta, None,
                       lambda a: (a["image_id"], a["category_id"], a["bbox"])
                       if a["category_id"] in ids_lvis else None)
        for img, cat, bbox in d["annotations"]:
            cajas_lvis[img].append((cat, bbox))
        for im in d["images"]:
            lvis_img[im["id"]] = (split, set(im["neg_category_ids"]),
                                  set(im["not_exhaustive_category_ids"]))
            assert im["id"] in imagenes, f"Imagen LVIS {im['id']} no está en COCO 2017"
    return imagenes, cajas_coco, cajas_lvis, lvis_img, licencias


def etiquetar(img: int, cajas_coco, cajas_lvis, lvis_img) -> tuple[dict, dict]:
    """Estado (P/p/N) y cajas [[x, y, w, h, ignorar]] de cada objeto en la imagen."""
    estados, cajas = {}, {}
    for obj, d in DICCIONARIO.items():
        if d["coco"]:
            cs = [c for c in cajas_coco.get(img, ()) if c[0] in d["coco"]]
            buenas = [b for _, b, crowd in cs if not crowd]
            if buenas:
                estados[obj] = "P"
                cajas[obj] = [[round(v, 1) for v in b] + [int(crowd)] for _, b, crowd in cs]
            elif not cs:
                estados[obj] = "N"
            continue
        if img not in lvis_img:
            continue
        _, neg, no_exh = lvis_img[img]
        propias = [b for cat, b in cajas_lvis.get(img, ()) if cat in d["lvis"]]
        relacionadas = [cat for cat, _ in cajas_lvis.get(img, ()) if cat in d["rel"]]
        if propias:
            estados[obj] = "p" if no_exh & set(d["lvis"]) else "P"
            cajas[obj] = [[round(v, 1) for v in b] + [0] for b in propias]
        elif d["lvis"][0] in neg and not relacionadas:
            estados[obj] = "N"
    return estados, cajas


def seleccionar(imagenes, cajas_coco, cajas_lvis, lvis_img, max_pos: int, max_neg: int,
                semilla: int) -> dict[str, dict]:
    """Elige las imágenes de cada partición: hasta max_pos positivas por objeto (primero las
    exhaustivas) y hasta max_neg negativas verificadas, la mitad "difíciles" (imágenes que contienen
    otro objeto del diccionario) cuando el objeto es de COCO."""
    rng = random.Random(semilla)
    seleccion = {}
    for particion in ("calibracion", "evaluacion"):
        ids = sorted(i for i in imagenes
                     if (lvis_img.get(i, ("",))[0] == "val") == (particion == "evaluacion"))
        etiquetas = {i: etiquetar(i, cajas_coco, cajas_lvis, lvis_img) for i in ids}
        con_objeto = {i for i, (e, _) in etiquetas.items() if any(v in "Pp" for v in e.values())}
        elegidas: set[int] = set()
        for obj in OBJETOS:
            pos = [i for i in ids if etiquetas[i][0].get(obj) == "P"]
            pos_ne = [i for i in ids if etiquetas[i][0].get(obj) == "p"]
            rng.shuffle(pos), rng.shuffle(pos_ne)
            elegidas.update((pos + pos_ne)[:max_pos])
            neg = [i for i in ids if etiquetas[i][0].get(obj) == "N"]
            rng.shuffle(neg)
            if DICCIONARIO[obj]["coco"]:
                dificiles = [i for i in neg if i in con_objeto][: max_neg // 2]
                ya = set(dificiles)
                resto = [i for i in neg if i not in ya][: max_neg - len(dificiles)]
                elegidas.update(dificiles + resto)
            else:
                elegidas.update(neg[:max_neg])
        seleccion[particion] = {i: etiquetas[i] for i in sorted(elegidas)}
    return seleccion


# ---------------------------------------------------------------- imágenes

def jpeg_valido(ruta: Path) -> bool:
    if not ruta.exists() or ruta.stat().st_size < 1000:
        return False
    with ruta.open("rb") as f:
        inicio = f.read(8)
        f.seek(-8, io.SEEK_END)
        fin = f.read(8)
    # Alguna imagen de COCO es un PNG con extensión .jpg (p. ej. train2017/000000320612.jpg).
    if inicio.startswith(b"\x89PNG\r\n\x1a\n"):
        return fin.endswith(b"IEND\xaeB`\x82")
    return inicio[:2] == b"\xff\xd8" and fin[-2:] == b"\xff\xd9"


def descargar_imagen(info: dict) -> int:
    destino = IMAGENES / info["origen"] / info["fichero"]
    if jpeg_valido(destino):
        return 0
    destino.parent.mkdir(parents=True, exist_ok=True)
    url = f"http://images.cocodataset.org/{info['origen']}/{info['fichero']}"
    for intento in range(4):
        try:
            with urllib.request.urlopen(url, timeout=30) as r:
                datos = r.read()
            tmp = destino.with_suffix(".part")
            tmp.write_bytes(datos)
            tmp.rename(destino)
            if jpeg_valido(destino):
                return len(datos)
        except (urllib.error.URLError, TimeoutError, ConnectionError):
            pass
        time.sleep(2 ** intento)
    raise RuntimeError(f"No se pudo descargar {url}")


# ---------------------------------------------------------------- salida

def escribir(seleccion, imagenes, licencias, con_estados: bool = True) -> None:
    ANOTACIONES.mkdir(parents=True, exist_ok=True)
    columnas_estado = OBJETOS if con_estados else []
    with MANIFIESTO.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["id_imagen", "particion", "origen", "fichero", "licencia", "ancho", "alto"]
                   + columnas_estado)
        for particion, imgs in seleccion.items():
            salida = {
                "descripcion": "Subconjunto COCO 2017 + LVIS v1 (tarea T01). Cajas [x, y, ancho, "
                               "alto, ignorar] en píxeles, origen arriba a la izquierda. Estados: "
                               "P positivo exhaustivo, p positivo no exhaustivo, N negativo verificado.",
                "licencias_imagenes": licencias,
                "objetos": {o: DICCIONARIO[o] for o in OBJETOS},
                "imagenes": [],
            }
            for i, (estados, cajas) in imgs.items():
                info = imagenes[i]
                w.writerow([i, particion, info["origen"], info["fichero"], info["licencia"],
                            info["ancho"], info["alto"]] + [estados.get(o, "") for o in columnas_estado])
                salida["imagenes"].append({"id": i, **info, "ruta": f"{info['origen']}/{info['fichero']}",
                                           "estados": estados, "cajas": cajas})
            ruta = ANOTACIONES / f"{particion}.json"
            ruta.write_text(json.dumps(salida, ensure_ascii=False))
            print(f"{ruta.relative_to(DIR)}: {len(imgs)} imágenes, SHA-256 {sha256(ruta)[:16]}…")


def resumen(seleccion) -> str:
    filas = ["| Objeto | Fuente | Calibración P / p / N | Evaluación P / p / N |", "|---|---|--:|--:|"]
    tot = {}
    for obj in OBJETOS:
        celdas = []
        for particion in ("calibracion", "evaluacion"):
            c = defaultdict(int)
            for estados, _ in seleccion[particion].values():
                c[estados.get(obj, "")] += 1
            celdas.append(f"{c['P']} / {c['p']} / {c['N']}")
        fuente = "COCO" if DICCIONARIO[obj]["coco"] else "LVIS"
        filas.append(f"| {obj} | {fuente} | {celdas[0]} | {celdas[1]} |")
    for particion in seleccion:
        tot[particion] = len(seleccion[particion])
    filas.append(f"| **Imágenes** | | **{tot['calibracion']}** | **{tot['evaluacion']}** |")
    return "\n".join(filas)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--diccionario", choices=["t01", "completo"], default="t01",
                    help="t01: 17 objetos (T01, T03, D02); completo: los de objetos.csv (D04, V02)")
    ap.add_argument("--simular", action="store_true", help="selecciona y escribe el manifiesto, sin imágenes")
    ap.add_argument("--max-positivos", type=int, default=300)
    ap.add_argument("--max-negativos", type=int, default=300)
    ap.add_argument("--semilla", type=int, default=2026)
    ap.add_argument("--hilos", type=int, default=16)
    ap.add_argument("--fijar-hash", action="store_true", help="muestra el SHA-256 en vez de fallar")
    args = ap.parse_args()

    configurar(args.diccionario)
    descargar_anotaciones(args.fijar_hash)
    imagenes, cajas_coco, cajas_lvis, lvis_img, licencias = cargar()
    seleccion = seleccionar(imagenes, cajas_coco, cajas_lvis, lvis_img,
                            args.max_positivos, args.max_negativos, args.semilla)
    escribir(seleccion, imagenes, licencias, con_estados=args.diccionario == "t01")
    print(resumen(seleccion))
    if args.simular:
        return

    todas = {i for imgs in seleccion.values() for i in imgs}
    print(f"Descargando {len(todas)} imágenes con {args.hilos} hilos…")
    total, hechas = 0, 0
    with ThreadPoolExecutor(args.hilos) as ex:
        futuros = [ex.submit(descargar_imagen, imagenes[i]) for i in sorted(todas)]
        for fut in as_completed(futuros):
            total += fut.result()
            hechas += 1
            if hechas % 1000 == 0:
                print(f"  {hechas}/{len(todas)} ({total / 1e9:.2f} GB nuevos)")
    faltan = [i for i in todas if not jpeg_valido(IMAGENES / imagenes[i]["origen"] / imagenes[i]["fichero"])]
    print(f"Listo: {len(todas) - len(faltan)} imágenes válidas, {len(faltan)} con error.")


if __name__ == "__main__":
    main()
