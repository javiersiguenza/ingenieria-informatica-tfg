# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Prepara el conjunto de validación realista a partir de ORBIT (tarea T02).

ORBIT (Massiceti et al., 2021) son vídeos grabados por personas ciegas o con baja visión con sus
propios objetos. Licencia CC BY 4.0 (Figshare, DOI 10.25383/city.14294597.v3). Los vídeos de tipo
*clutter* (el objeto en su entorno, entre otros objetos) tienen una caja por fotograma con la
posición del objeto (`orbit_extra_annotations.zip`, repositorio microsoft/ORBIT-Dataset, MIT).

El dataset completo ocupa 97 GB, pero solo hacen falta los vídeos *clutter* de los objetos que
están en el diccionario de la app. Figshare sirve los ZIP desde S3, que admite peticiones por
rangos (HTTP 206): el script lee el índice central de cada ZIP remoto y descarga únicamente los
fotogramas necesarios, sin bajar el ZIP entero.

Como el detector no se entrena (vocabulario abierto, sin entrenamiento previo), se usan los vídeos
de las tres particiones de ORBIT (train, validation y test): ninguna se usa para ajustar el modelo.

Las imágenes NO se versionan (privacidad de los participantes y tamaño): se guardan en `datos/orbit/fotogramas/`, `anotaciones/` y `fuentes/`, dentro del
repo pero sin versionar. Solo se versionan este script, el README y el manifiesto
(`manifiesto_orbit.csv`, metadatos por vídeo).

Uso:
    python datos/orbit/preparar_orbit.py --simular        # solo cuenta vídeos, fotogramas y MB
    python datos/orbit/preparar_orbit.py                  # descarga y extrae
    python datos/orbit/preparar_orbit.py --particiones validation
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import io
import json
import time
import urllib.error
import urllib.request
import zipfile
from collections import defaultdict
from pathlib import Path

REPO_DIR = Path(__file__).resolve().parent
DESTINO_POR_DEFECTO = REPO_DIR  # datos/orbit/ del repo; las imágenes están en .gitignore

FIGSHARE_ARTICULO = "https://api.figshare.com/v2/articles/14294597"
# ZIP a tamaño original (1080x1080). Los *_224 están reducidos y no sirven para el detector (640).
ZIPS = {
    "validation": ("https://ndownloader.figshare.com/files/27188237", "1a7daaad07eaf3375375396322e72240"),
    "test": ("https://ndownloader.figshare.com/files/27346766", "9b1b7064f4f762c00c0158f12537daff"),
    "train": ("https://ndownloader.figshare.com/files/27189155", "133ab0dd5635bf4083d352ab7858ed3b"),
}
GITHUB_DATA = "https://github.com/microsoft/ORBIT-Dataset/raw/master/data/"
FICHEROS_GITHUB = [
    "orbit_extra_annotations.zip",
    "object_clusters_benchmark.txt",
    "orbit_train_object_cluster_labels.json",
    "orbit_validation_object_cluster_labels.json",
    "orbit_test_object_cluster_labels.json",
]

# Entrada del diccionario de la app (poc/scripts/05_vectores_consultas.py) -> grupos de ORBIT.
# Los índices son la línea (desde 0) de object_clusters_benchmark.txt, donde ORBIT agrupa las
# etiquetas libres que puso cada participante ("my keys", "house keys"...). Sin equivalente en
# ORBIT: libro, silla (no hay grupos con esos objetos).
DICCIONARIO_A_GRUPOS = {
    "llaves": [0],              # keys, house keys, keychain...
    "cartera": [2],             # wallet, purse, coin purse...
    "auriculares": [5, 6, 7],   # 5 earphones/airpods, 6 headphones (diadema), 7 wireless earphones
    "mando a distancia": [10],  # remote, tv remote...
    "portátil": [15],           # my laptop
    "móvil": [18],              # phone, mobile phone, iphone...
    "ratón": [19],              # mouse
    "zapato": [31],             # slippers, trainers, shoes, boot
    "gafas de sol": [39],       # sunglasses, dark glasses
    "gafas": [40],              # reading glasses, glasses
    "mochila": [60],            # backpack, bag, shoulder bag
    "cojín": [78],              # cushion
    "taza": [94],               # mug, cup
    "botella": [105, 114],      # 105 botellas de bebida alcohólica, 114 water bottle, bottle
}
GRUPO_A_ENTRADA = {g: e for e, gs in DICCIONARIO_A_GRUPOS.items() for g in gs}


# --------------------------------------------------------------------------------------------
# Lectura de un ZIP remoto por rangos HTTP
# --------------------------------------------------------------------------------------------
class FicheroHTTP(io.IOBase):
    """Fichero de solo lectura y con `seek` sobre una URL que admite `Range`.

    Lee en bloques grandes y guarda el último en memoria: los fotogramas de un mismo vídeo están
    contiguos en el ZIP, así que extraerlos en orden de posición cuesta pocas peticiones.
    """

    BLOQUE = 16 * 1024 * 1024

    def __init__(self, url: str):
        self.url_original = url
        self.url = self._resolver()
        self.pos = 0
        self.tam = self._tamano()
        self.cache_ini, self.cache = -1, b""
        self.bytes_descargados = 0

    def _resolver(self) -> str:
        # Figshare redirige a una URL firmada de S3 que caduca: se vuelve a pedir si da 403.
        req = urllib.request.Request(self.url_original, headers={"Range": "bytes=0-0"})
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.geturl()

    def _tamano(self) -> int:
        req = urllib.request.Request(self.url, headers={"Range": "bytes=0-0"})
        with urllib.request.urlopen(req, timeout=60) as r:
            if r.status != 206:
                raise RuntimeError("El servidor no admite peticiones por rangos")
            return int(r.headers["Content-Range"].split("/")[1])

    def _pedir(self, ini: int, fin: int) -> bytes:
        for intento in range(6):
            try:
                req = urllib.request.Request(self.url, headers={"Range": f"bytes={ini}-{fin}"})
                with urllib.request.urlopen(req, timeout=120) as r:
                    datos = r.read()
                if len(datos) != fin - ini + 1:
                    raise IOError("respuesta incompleta")
                self.bytes_descargados += len(datos)
                return datos
            except (urllib.error.URLError, IOError, TimeoutError) as e:
                if isinstance(e, urllib.error.HTTPError) and e.code == 403:
                    self.url = self._resolver()
                time.sleep(2 ** intento)
        raise IOError(f"No se pudo descargar el rango {ini}-{fin}")

    def readable(self) -> bool:
        return True

    def seekable(self) -> bool:
        return True

    def tell(self) -> int:
        return self.pos

    def seek(self, offset: int, whence: int = 0) -> int:
        self.pos = {0: offset, 1: self.pos + offset, 2: self.tam + offset}[whence]
        return self.pos

    def read(self, n: int = -1) -> bytes:
        if n < 0:
            n = self.tam - self.pos
        n = min(n, self.tam - self.pos)
        if n <= 0:
            return b""
        fin = self.pos + n
        if not (self.cache_ini <= self.pos and fin <= self.cache_ini + len(self.cache)):
            if n > self.BLOQUE:  # lecturas grandes (índice central): directas, sin caché
                datos = self._pedir(self.pos, fin - 1)
                self.pos = fin
                return datos
            self.cache_ini = self.pos
            self.cache = self._pedir(self.pos, min(self.pos + self.BLOQUE, self.tam) - 1)
        i = self.pos - self.cache_ini
        self.pos = fin
        return self.cache[i:i + n]


# --------------------------------------------------------------------------------------------
def descargar(url: str, destino: Path) -> None:
    if destino.exists():
        return
    print(f"  descargando {destino.name}")
    with urllib.request.urlopen(url, timeout=120) as r:
        destino.write_bytes(r.read())


def comprobar_licencia() -> dict:
    """Consulta la ficha de Figshare y comprueba que la licencia sigue siendo CC BY 4.0."""
    with urllib.request.urlopen(FIGSHARE_ARTICULO, timeout=60) as r:
        ficha = json.load(r)
    licencia = ficha["license"]["name"]
    if licencia != "CC BY 4.0":
        raise SystemExit(f"La licencia de ORBIT ha cambiado a '{licencia}': revisar antes de usarlo")
    md5 = {f["name"]: f.get("computed_md5") or f.get("supplied_md5") for f in ficha["files"]}
    for particion, (_, esperado) in ZIPS.items():
        if md5.get(f"{particion}.zip") != esperado:
            raise SystemExit(f"El MD5 de {particion}.zip en Figshare ha cambiado: revisar")
    print(f"Licencia: {licencia} · {ficha['title'][:60]}… v{ficha['version']} · DOI {ficha['doi']}")
    return ficha


def videos_seleccionados(destino: Path, particiones: list[str]) -> list[dict]:
    """Vídeos clutter cuyo grupo de ORBIT corresponde a una entrada del diccionario."""
    grupos = [l.strip() for l in (destino / "fuentes" / "object_clusters_benchmark.txt").open()]
    videos = []
    with zipfile.ZipFile(destino / "fuentes" / "orbit_extra_annotations.zip") as z:
        for particion in particiones:
            etiquetas = json.loads((destino / "fuentes" / f"orbit_{particion}_object_cluster_labels.json").read_text())
            for nombre in sorted(z.namelist()):
                if not nombre.startswith(f"{particion}/") or "--clutter--" not in nombre:
                    continue
                video = Path(nombre).stem
                grupo = etiquetas.get(video)
                if grupo not in GRUPO_A_ENTRADA:
                    continue
                anot = json.loads(z.read(nombre))
                usuario, objeto, _, _ = video.split("--", 3)  # el id del vídeo puede contener "--"
                con_caja = sum(1 for a in anot.values() if a.get("object_bounding_box"))
                videos.append({
                    "particion": particion, "usuario": usuario, "objeto_orbit": objeto,
                    "grupo_orbit": grupo, "grupo_etiquetas": grupos[grupo],
                    "entrada_diccionario": GRUPO_A_ENTRADA[grupo], "video": video,
                    "fotogramas": len(anot), "fotogramas_con_objeto": con_caja,
                    "fotogramas_sin_objeto": len(anot) - con_caja,
                    "anotacion": nombre,
                })
    return videos


def extraer(destino: Path, videos: list[dict], simular: bool) -> None:
    por_particion = defaultdict(list)
    for v in videos:
        por_particion[v["particion"]].append(v)
    for particion, lista in por_particion.items():
        url, _ = ZIPS[particion]
        print(f"\n[{particion}] leyendo el índice del ZIP remoto…")
        remoto = FicheroHTTP(url)
        with zipfile.ZipFile(remoto) as z:
            # Se empareja por la carpeta del vídeo (ruta: particion/usuario/objeto/clutter/video/
            # fotograma.jpg). La carpeta del objeto no siempre coincide con el nombre del vídeo
            # (p. ej. "door keys" frente a "door-keys"), así que no se usa.
            ids = {v["video"] for v in lista}
            miembros = [m for m in z.infolist() if not m.is_dir()
                        and "/clutter/" in m.filename and m.filename.split("/")[-2] in ids]
            faltan = ids - {m.filename.split("/")[-2] for m in miembros}
            if faltan:
                raise SystemExit(f"[{particion}] {len(faltan)} vídeos no están en el ZIP: {sorted(faltan)[:3]}")
            mb = sum(m.compress_size for m in miembros) / 1e6
            print(f"[{particion}] {len(lista)} vídeos · {len(miembros)} fotogramas · {mb:.0f} MB "
                  f"(ZIP completo: {remoto.tam / 1e9:.1f} GB)")
            if simular:
                continue
            miembros.sort(key=lambda m: m.header_offset)
            salida = destino / "fotogramas"
            t0 = time.time()
            for i, m in enumerate(miembros, 1):
                ruta = salida / m.filename
                if ruta.exists() and ruta.stat().st_size == m.file_size:
                    continue
                ruta.parent.mkdir(parents=True, exist_ok=True)
                ruta.write_bytes(z.read(m))  # zipfile comprueba el CRC-32 de cada fotograma
                if i % 2000 == 0:
                    vel = remoto.bytes_descargados / 1e6 / (time.time() - t0)
                    print(f"  {i}/{len(miembros)} fotogramas · {vel:.1f} MB/s")
            print(f"[{particion}] hecho: {remoto.bytes_descargados / 1e6:.0f} MB descargados")


def guardar_anotaciones(destino: Path, videos: list[dict]) -> None:
    """Copia la anotación por fotograma de cada vídeo junto a sus imágenes."""
    with zipfile.ZipFile(destino / "fuentes" / "orbit_extra_annotations.zip") as z:
        for v in videos:
            ruta = destino / "anotaciones" / v["anotacion"]
            ruta.parent.mkdir(parents=True, exist_ok=True)
            ruta.write_bytes(z.read(v["anotacion"]))


def escribir_manifiesto(videos: list[dict], sha_anot: str) -> None:
    campos = ["particion", "usuario", "objeto_orbit", "grupo_orbit", "entrada_diccionario",
              "video", "fotogramas", "fotogramas_con_objeto", "fotogramas_sin_objeto"]
    ruta = REPO_DIR / "manifiesto_orbit.csv"
    with ruta.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=campos, extrasaction="ignore")
        w.writeheader()
        w.writerows(videos)
    print(f"\nManifiesto: {ruta.relative_to(REPO_DIR.parent.parent)} ({len(videos)} vídeos)")
    print(f"SHA-256 de orbit_extra_annotations.zip: {sha_anot}")


def resumen(videos: list[dict]) -> None:
    filas = defaultdict(lambda: [0, 0, set()])
    for v in videos:
        f = filas[v["entrada_diccionario"]]
        f[0] += 1
        f[1] += v["fotogramas_con_objeto"]
        f[2].add(v["usuario"])
    print(f"\n{'Entrada':<20}{'vídeos':>8}{'fotogr.':>9}{'personas':>10}")
    for e in DICCIONARIO_A_GRUPOS:
        n, fr, us = filas[e]
        print(f"{e:<20}{n:>8}{fr:>9}{len(us):>10}")
    print(f"{'TOTAL':<20}{len(videos):>8}{sum(v['fotogramas_con_objeto'] for v in videos):>9}"
          f"{len({v['usuario'] for v in videos}):>10}")


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--destino", type=Path, default=DESTINO_POR_DEFECTO)
    p.add_argument("--particiones", nargs="+", choices=list(ZIPS), default=list(ZIPS))
    p.add_argument("--simular", action="store_true", help="no descarga imágenes")
    a = p.parse_args()

    a.destino.mkdir(parents=True, exist_ok=True)
    comprobar_licencia()
    (a.destino / "fuentes").mkdir(exist_ok=True)
    for f in FICHEROS_GITHUB:
        descargar(GITHUB_DATA + f, a.destino / "fuentes" / f)
    sha_anot = hashlib.sha256((a.destino / "fuentes" / "orbit_extra_annotations.zip").read_bytes()).hexdigest()

    videos = videos_seleccionados(a.destino, a.particiones)
    resumen(videos)
    extraer(a.destino, videos, a.simular)
    if not a.simular:
        guardar_anotaciones(a.destino, videos)
        escribir_manifiesto(videos, sha_anot)


if __name__ == "__main__":
    main()
