# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Prueba 1 (plan B): exportar YOLO-World a Core ML con un vocabulario fijo.

Proyecto desarrollado como parte del Trabajo de Fin de Estudios del
Grado en Ingeniería Informática de UNIR.

Comprueba que la cadena PyTorch -> Core ML funciona y mide el tamaño del
modelo resultante. El vocabulario queda fijado en el momento de exportar.
"""

import json
import sys
import time
from pathlib import Path

from ultralytics import YOLOWorld

POC_DIR = Path(__file__).resolve().parent.parent
MODELS_DIR = POC_DIR / "models"
RESULTS_DIR = POC_DIR / "results"

VOCABULARIO = [
    "glasses", "sunglasses", "keys", "wallet", "remote control", "mobile phone",
    "cup", "mug", "bottle", "book", "pen", "headphones", "earbuds case",
    "watch", "backpack", "shoe", "umbrella", "medicine box", "charger", "laptop",
]


def main(variante: str = "yolov8s-worldv2") -> None:
    MODELS_DIR.mkdir(exist_ok=True)
    RESULTS_DIR.mkdir(exist_ok=True)

    modelo = YOLOWorld(str(MODELS_DIR / f"{variante}.pt"))
    modelo.set_classes(VOCABULARIO)

    inicio = time.perf_counter()
    ruta = modelo.export(format="coreml", imgsz=640, nms=True, half=True)
    segundos = time.perf_counter() - inicio

    ruta = Path(ruta)
    tamano_mb = sum(f.stat().st_size for f in ruta.rglob("*") if f.is_file()) / 1e6
    resultado = {
        "prueba": "01_vocab_fijo",
        "variante": variante,
        "clases": len(VOCABULARIO),
        "modelo_coreml": ruta.name,
        "tamano_mb": round(tamano_mb, 1),
        "segundos_exportacion": round(segundos, 1),
    }
    (RESULTS_DIR / f"01_{variante}.json").write_text(json.dumps(resultado, indent=2))
    print(json.dumps(resultado, indent=2))


if __name__ == "__main__":
    main(*sys.argv[1:])
