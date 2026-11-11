# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Prueba 5: diccionario de consultas con vectores precalculados para la app iOS.

Proyecto desarrollado como parte del Trabajo de Fin de Estudios del
Grado en Ingeniería Informática de UNIR.

Genera poc/ios/Sources/consultas.json: para cada objeto, su nombre en español, las formulaciones en
inglés usadas con CLIP y el vector normalizado de 512 dimensiones: la media de los vectores de todas
las formulaciones ("prompt ensembling"), calculados con el codificador Core ML.
Es la primera versión del diccionario de la opción A (vectores precalculados en el teléfono).
"""

import json
from pathlib import Path

import clip
import coremltools as ct
import numpy as np

POC_DIR = Path(__file__).resolve().parent.parent
MODELS_DIR = POC_DIR / "models"
SALIDA = POC_DIR / "ios" / "Sources" / "consultas.json"

# Formulaciones por objeto (las de "gafas" salen de la calibración de la prueba 6) y rango de
# tamaño físico plausible en metros (lado mayor), con margen amplio: la app descarta detecciones
# cuyo tamaño, estimado con la distancia del LiDAR, quede fuera del rango.
DICCIONARIO = [
    ("gafas", ["glasses", "a pair of glasses"], (0.08, 0.22)),
    ("gafas negras", ["black glasses"], (0.08, 0.22)),
    ("gafas de sol", ["sunglasses"], (0.08, 0.22)),
    ("llaves", ["keys"], (0.03, 0.18)),
    ("mando a distancia", ["remote control"], (0.08, 0.30)),
    ("móvil", ["mobile phone"], (0.08, 0.22)),
    ("cartera", ["wallet"], (0.06, 0.25)),
    ("libro", ["book"], (0.10, 0.45)),
    ("taza", ["mug"], (0.05, 0.20)),
    ("botella", ["bottle"], (0.10, 0.45)),
    ("mochila", ["backpack"], (0.25, 0.75)),
    ("zapato", ["shoe"], (0.15, 0.40)),
    ("auriculares", ["headphones"], (0.08, 0.30)),
    ("portátil", ["laptop"], (0.25, 0.55)),
    ("ratón", ["computer mouse"], (0.05, 0.18)),
    ("silla", ["chair"], (0.35, 1.30)),
    ("cojín", ["cushion"], (0.25, 0.75)),
]


def main() -> None:
    codificador = ct.models.MLModel(str(MODELS_DIR / "clip-vitb32-texto.mlpackage"))
    consultas = []
    for es, formulaciones, (minimo, maximo) in DICCIONARIO:
        vectores = []
        for f in formulaciones:
            tokens = clip.tokenize([f]).numpy().astype(np.int32)
            v = codificador.predict({"tokens": tokens})["embedding"].astype(np.float32).ravel()
            vectores.append(v / np.linalg.norm(v))
        vector = np.mean(vectores, axis=0)
        vector /= np.linalg.norm(vector)
        consultas.append({"es": es, "en": " | ".join(formulaciones),
                          "tamano": [minimo, maximo],
                          "vector": [round(float(v), 6) for v in vector]})
    SALIDA.write_text(json.dumps(consultas, ensure_ascii=False))
    print(f"{len(consultas)} consultas -> {SALIDA} ({SALIDA.stat().st_size / 1024:.0f} KB)")


if __name__ == "__main__":
    main()
