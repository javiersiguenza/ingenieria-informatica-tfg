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

# Formulaciones por objeto. Las de "gafas" salen de la calibración de la prueba 6.
DICCIONARIO = [
    ("gafas", ["glasses", "a pair of glasses"]),
    ("gafas negras", ["black glasses"]),
    ("gafas de sol", ["sunglasses"]),
    ("llaves", ["keys"]),
    ("mando a distancia", ["remote control"]),
    ("móvil", ["mobile phone"]),
    ("cartera", ["wallet"]),
    ("libro", ["book"]),
    ("taza", ["mug"]),
    ("botella", ["bottle"]),
    ("mochila", ["backpack"]),
    ("zapato", ["shoe"]),
    ("auriculares", ["headphones"]),
    ("portátil", ["laptop"]),
    ("ratón", ["computer mouse"]),
    ("silla", ["chair"]),
    ("cojín", ["cushion"]),
]


def main() -> None:
    codificador = ct.models.MLModel(str(MODELS_DIR / "clip-vitb32-texto.mlpackage"))
    consultas = []
    for es, formulaciones in DICCIONARIO:
        vectores = []
        for f in formulaciones:
            tokens = clip.tokenize([f]).numpy().astype(np.int32)
            v = codificador.predict({"tokens": tokens})["embedding"].astype(np.float32).ravel()
            vectores.append(v / np.linalg.norm(v))
        vector = np.mean(vectores, axis=0)
        vector /= np.linalg.norm(vector)
        consultas.append({"es": es, "en": " | ".join(formulaciones),
                          "vector": [round(float(v), 6) for v in vector]})
    SALIDA.write_text(json.dumps(consultas, ensure_ascii=False))
    print(f"{len(consultas)} consultas -> {SALIDA} ({SALIDA.stat().st_size / 1024:.0f} KB)")


if __name__ == "__main__":
    main()
