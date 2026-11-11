# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""D03 — Lectura y validación del diccionario de objetos (fuente única: objetos.csv).

objetos.csv (separador «;», UTF-8) tiene una fila por objeto:
  id         identificador estable (ASCII), el que usan la app, las métricas y D04
  categoria  agrupación para el selector de la app y para la memoria
  es         nombres en español separados por «|»; el primero es el que se muestra y se dice
  en         formulaciones en inglés separadas por «|»; el vector es la media normalizada de
             todas («prompt ensembling», como en T03) y la primera es el texto de referencia
  tam_min, tam_max  rango plausible del lado mayor en metros (filtro de plausibilidad con LiDAR)
  coco       categoría de COCO, si la hay (manda en presencia/ausencia, regla de T01)
  lvis       ids de LVIS v1 que cuentan como el objeto (el primero es la categoría principal)
  lvis_rel   ids de LVIS relacionados o ambiguos: ni positivos ni negativos al calibrar
  notas      texto libre

Las columnas coco/lvis/lvis_rel no las usa la app: sirven para que D04 calibre el umbral de cada
objeto con COCO/LVIS sin etiquetar nada a mano. Los objetos sin categoría en ninguno de los dos
reciben el umbral por defecto.

Este módulo solo usa la biblioteca estándar: lo importan el generador y las pruebas.
"""

from __future__ import annotations

import csv
import json
import unicodedata
import zipfile
from dataclasses import dataclass, field
from pathlib import Path

DIR = Path(__file__).resolve().parent
CSV = DIR / "objetos.csv"
RAIZ = DIR.parent.parent
LVIS_VAL = RAIZ / "datos" / "coco_lvis" / "fuentes" / "lvis_v1_val.json.zip"
COCO = RAIZ / "datos" / "coco_lvis" / "fuentes" / "annotations_trainval2017.zip"

VOCALES = "aeiouáéíóú"
SIN_TILDE = str.maketrans("áéíóú", "aeiou")
# Préstamos cuyo plural no sigue las reglas: «tablet» → «tablets», no «tabletes».
PLURALES_IRREGULARES = {"tablet": "tablets"}


@dataclass
class Objeto:
    id: str
    categoria: str
    es: list[str]
    en: list[str]
    tamano: tuple[float, float]
    coco: str | None
    lvis: list[int]
    lvis_rel: list[int]
    notas: str = ""
    plurales: list[str] = field(default_factory=list)

    @property
    def nombres(self) -> list[str]:
        """Nombres explícitos y, detrás, los plurales generados (sin repetir)."""
        vistos, salida = set(), []
        for n in self.es + self.plurales:
            if normalizar(n) not in vistos:
                vistos.add(normalizar(n))
                salida.append(n)
        return salida


def normalizar(texto: str) -> str:
    """La misma normalización que DiccionarioDeConsultas.normalizar en Swift: sin mayúsculas ni tildes."""
    sin_marcas = "".join(c for c in unicodedata.normalize("NFD", texto) if unicodedata.category(c) != "Mn")
    return sin_marcas.casefold().strip()


def plural(palabra: str) -> str | None:
    """Plural de una palabra española con las reglas regulares (RAE); None si no aplica.

    Solo se pluralizan nombres de una palabra en minúsculas: en los compuestos («mando a distancia»)
    y en las siglas («DNI») las reglas simples fallan, y si hace falta el plural se escribe a mano.
    """
    if palabra in PLURALES_IRREGULARES:
        return PLURALES_IRREGULARES[palabra]
    if " " in palabra or not palabra.islower() or palabra[-1] in "sx":
        return None
    if palabra[-1] in VOCALES:
        return palabra + "s"
    if palabra[-1] == "z":
        return palabra[:-1] + "ces"
    # Aguda acabada en n con tilde en la última sílaba: ratón → ratones, cojín → cojines.
    if palabra[-1] == "n" and palabra[-2] in "áéíóú":
        return palabra[:-2] + palabra[-2].translate(SIN_TILDE) + "nes"
    return palabra + "es"


def _lista(celda: str) -> list[str]:
    return [p.strip() for p in celda.split("|") if p.strip()]


def cargar(ruta: Path = CSV) -> list[Objeto]:
    objetos = []
    with ruta.open(encoding="utf-8-sig", newline="") as f:
        for n, fila in enumerate(csv.DictReader(f, delimiter=";"), start=2):
            if None in fila:  # un «;» suelto (p. ej. en las notas) desplaza las columnas
                raise ValueError(f"{ruta.name}, línea {n}: más columnas de las esperadas")
            o = Objeto(
                id=fila["id"].strip(),
                categoria=fila["categoria"].strip(),
                es=_lista(fila["es"]),
                en=_lista(fila["en"]),
                tamano=(float(fila["tam_min"]), float(fila["tam_max"])),
                coco=fila["coco"].strip() or None,
                lvis=[int(x) for x in _lista(fila["lvis"])],
                lvis_rel=[int(x) for x in _lista(fila["lvis_rel"])],
                notas=fila["notas"].strip(),
            )
            o.plurales = [p for p in (plural(n) for n in o.es) if p]
            objetos.append(o)
    return objetos


def categorias_lvis() -> dict[int, str] | None:
    if not LVIS_VAL.exists():
        return None
    with zipfile.ZipFile(LVIS_VAL) as z, z.open("lvis_v1_val.json") as f:
        return {c["id"]: c["name"] for c in json.load(f)["categories"]}


def categorias_coco() -> set[str] | None:
    if not COCO.exists():
        return None
    with zipfile.ZipFile(COCO) as z, z.open("annotations/instances_val2017.json") as f:
        return {c["name"] for c in json.load(f)["categories"]}


def validar(objetos: list[Objeto], lvis: dict[int, str] | None = None,
            coco: set[str] | None = None) -> list[str]:
    """Devuelve la lista de errores (vacía si el diccionario es coherente)."""
    errores = []
    ids = [o.id for o in objetos]
    for i in {i for i in ids if ids.count(i) > 1}:
        errores.append(f"id repetido: {i}")
    duenos: dict[str, str] = {}
    for o in objetos:
        if not o.id.isascii() or not o.id.replace("_", "").isalnum():
            errores.append(f"{o.id}: el id debe ser ASCII alfanumérico con «_»")
        if not o.es or not o.en:
            errores.append(f"{o.id}: faltan nombres en español o formulaciones en inglés")
        minimo, maximo = o.tamano
        if not 0 < minimo < maximo <= 3:
            errores.append(f"{o.id}: rango de tamaño incoherente {o.tamano}")
        for n in o.nombres:
            clave = normalizar(n)
            if clave in duenos and duenos[clave] != o.id:
                errores.append(f"nombre «{n}» en {duenos[clave]} y en {o.id}")
            duenos.setdefault(clave, o.id)
        if set(o.lvis) & set(o.lvis_rel):
            errores.append(f"{o.id}: un id LVIS no puede ser a la vez positivo y relacionado")
        if lvis is not None:
            for i in o.lvis + o.lvis_rel:
                if i not in lvis:
                    errores.append(f"{o.id}: id LVIS inexistente {i}")
        if coco is not None and o.coco and o.coco not in coco:
            errores.append(f"{o.id}: categoría COCO inexistente «{o.coco}»")
    return errores
