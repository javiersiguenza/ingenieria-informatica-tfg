# SPDX-License-Identifier: AGPL-3.0-only
"""T03 — Latencia de los detectores Core ML en el Mac (referencia; la decisiva es la del iPhone).

Proyecto desarrollado como parte del Trabajo de Fin de Estudios del
Grado en Ingeniería Informática de UNIR.

Mismo protocolo que la app benchmark/ios: carga, primera inferencia, 10 de calentamiento y
100 medidas por modelo y unidad de cómputo, con entrada sintética 640x640 y vector de texto fijo.
Incluye la sobrecarga de la llamada desde Python (coremltools), del orden de décimas de ms.
Ejecutar con el Mac sin otra carga (no a la vez que precision_coco_lvis.py).

Uso: poc/.venv/bin/python benchmark/latencia_mac.py
"""

from __future__ import annotations

import json
import platform
import subprocess
import time
from datetime import datetime
from pathlib import Path

import coremltools as ct
import numpy as np
from PIL import Image

from precision_coco_lvis import CANDIDATOS, RESULTADOS

MODELOS = Path(__file__).resolve().parent / "modelos" / "coreml"
UNIDADES = {"all": ct.ComputeUnit.ALL, "cpuAndNeuralEngine": ct.ComputeUnit.CPU_AND_NE,
            "cpuAndGPU": ct.ComputeUnit.CPU_AND_GPU}
REPS, CALENTAMIENTO = 100, 10


def main() -> None:
    x, y = np.meshgrid(np.arange(640), np.arange(640))
    imagen = Image.fromarray(np.dstack([x % 256, y % 256, (x + y) % 256]).astype(np.uint8))
    texto = np.sin(np.arange(512) * 0.37).astype(np.float32)
    texto = (texto / np.linalg.norm(texto)).reshape(1, 1, 512)
    entrada = {"imagen": imagen, "texto": texto}

    chip = subprocess.run(["sysctl", "-n", "machdep.cpu.brand_string"], capture_output=True, text=True).stdout.strip()
    informe = {"dispositivo": chip, "sistema": f"macOS {platform.mac_ver()[0]}",
               "fecha": datetime.now().isoformat(timespec="seconds"),
               "repeticiones": REPS, "calentamiento": CALENTAMIENTO, "medidas": []}
    for nombre in CANDIDATOS:
        for clave, unidad in UNIDADES.items():
            t0 = time.perf_counter()
            modelo = ct.models.MLModel(str(MODELOS / f"{nombre}.mlpackage"), compute_units=unidad)
            carga = (time.perf_counter() - t0) * 1000
            t1 = time.perf_counter()
            modelo.predict(entrada)
            primera = (time.perf_counter() - t1) * 1000
            for _ in range(CALENTAMIENTO):
                modelo.predict(entrada)
            tiempos = []
            for _ in range(REPS):
                t = time.perf_counter()
                modelo.predict(entrada)
                tiempos.append((time.perf_counter() - t) * 1000)
            t = np.array(tiempos)
            medida = {"modelo": nombre, "unidades": clave, "ruta": "modelo",
                      "cargaMs": round(carga, 2), "primeraMs": round(primera, 2),
                      "medianaMs": round(float(np.median(t)), 2), "p90Ms": round(float(np.percentile(t, 90)), 2),
                      "mediaMs": round(float(t.mean()), 2), "minimoMs": round(float(t.min()), 2),
                      "repeticiones": REPS}
            informe["medidas"].append(medida)
            print(f"{nombre:16s} {clave:20s} mediana {medida['medianaMs']:6.2f} ms  p90 {medida['p90Ms']:6.2f}  "
                  f"carga {medida['cargaMs']:7.0f} ms", flush=True)
            time.sleep(1)
    (RESULTADOS / "latencia_mac.json").write_text(json.dumps(informe, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
