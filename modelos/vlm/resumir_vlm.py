# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""D14 — Tabla comparativa de los modelos de la ruta lenta a partir de modelos/resultados/vlm/*.json.

Además del resumen de evaluar_vlm.py, separa los recortes por tamaño de la caja del detector
(lado menor < 64 px o ≥ 64 px en la foto original): en la app el usuario pregunta «¿es esto?»
cuando ya está cerca, con el objeto grande en la imagen, así que el grupo grande es el más
representativo del uso real.

Uso: python3 modelos/vlm/resumir_vlm.py   (solo biblioteca estándar)
"""

from __future__ import annotations

import json
from pathlib import Path

DIR = Path(__file__).resolve().parent
RESULTADOS = DIR.parent / "resultados" / "vlm"
LADO_PEQUENO = 64


def metricas(filas: list[dict]) -> dict:
    tp = sum(f["verdad"] and f["veredicto"] == "si" for f in filas)
    fn = sum(f["verdad"] and f["veredicto"] != "si" for f in filas)
    fp = sum(not f["verdad"] and f["veredicto"] == "si" for f in filas)
    tn = sum(not f["verdad"] and f["veredicto"] != "si" for f in filas)
    n = len(filas)
    return {"n": n, "exactitud": (tp + tn) / n if n else 0, "conserva": tp / max(tp + fn, 1),
            "rechaza": tn / max(tn + fp, 1), "precision": tp / max(tp + fp, 1)}


def main() -> None:
    manifiesto = json.loads((DIR / "datos" / "manifiesto.json").read_text())["muestras"]
    lado = {(m["objeto"], m["imagen"]): min(m["caja"][2] - m["caja"][0], m["caja"][3] - m["caja"][1])
            for m in manifiesto}
    print("| Modelo | Exactitud | Conserva aciertos | Rechaza alarmas | Precisión (antes → después) "
          "| Exactitud cajas < 64 px | Exactitud cajas ≥ 64 px | ms Mac (mediana) | Memoria MLX (MB) |")
    print("|---|---|---|---|---|---|---|---|---|")
    for ruta in sorted(RESULTADOS.glob("*.json")):
        if "prueba" in ruta.stem:
            continue
        datos = json.loads(ruta.read_text())
        r, filas = datos["resumen"], datos["respuestas"]
        pequenas = metricas([f for f in filas if lado[(f["objeto"], f["imagen"])] < LADO_PEQUENO])
        grandes = metricas([f for f in filas if lado[(f["objeto"], f["imagen"])] >= LADO_PEQUENO])
        print(f"| {ruta.stem} | {r['exactitud']:.3f} | {r['conserva_aciertos']:.3f} | {r['rechaza_alarmas']:.3f} "
              f"| {r['precision_antes']:.3f} → {r['precision_despues']:.3f} "
              f"| {pequenas['exactitud']:.3f} (n={pequenas['n']}) | {grandes['exactitud']:.3f} (n={grandes['n']}) "
              f"| {r['ms_mediana']:.0f} | {r['memoria_max_mb']:.0f} |")


if __name__ == "__main__":
    main()
