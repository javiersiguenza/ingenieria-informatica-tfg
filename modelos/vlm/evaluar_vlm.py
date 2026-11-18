# /// script
# requires-python = ">=3.11,<3.14"
# dependencies = ["mlx-vlm==0.8.0", "pillow", "numpy"]
# ///
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""D14 (2/2) — Comparación de modelos de visión y lenguaje para la verificación «¿es esto?» (RF-07).

Pregunta a cada VLM, por cada recorte del conjunto de preparar_verificacion.py, «Is this a <objeto>?
Answer yes or no.» y compara la respuesta con la verdad (acierto o alarma falsa del detector).
Se ejecuta con MLX en el Mac (la misma biblioteca de base que MLX Swift en el iPhone), así que
la precisión es la del modelo que irá en la app; las latencias del Mac solo sirven para comparar
modelos entre sí: la del iPhone se mide en la app.

Métricas por modelo:
  exactitud          aciertos / total (el criterio provisional de RF-07 es ≥ 80 %)
  conserva_aciertos  de las detecciones buenas, las que el VLM confirma (sensibilidad)
  rechaza_alarmas    de las alarmas falsas, las que el VLM rechaza (especificidad)
  precision_antes    precisión del detector en el conjunto (≈ 50 % por construcción)
  precision_despues  precisión si se descartan las detecciones que el VLM rechaza
  respuestas_raras   respuestas que no empiezan por yes/no (cuentan como «no»)
  ms_mediana / ms_p95 por pregunta (imagen + texto + ≤ 3 tokens), memoria máxima de MLX

Uso:
  uv run modelos/vlm/evaluar_vlm.py --modelo mlx-community/SmolVLM2-256M-Video-Instruct-mlx
  uv run modelos/vlm/evaluar_vlm.py --modelo <ruta local cuantizada> --nombre smolvlm2-500m-8bit
  uv run modelos/vlm/evaluar_vlm.py --limite 40   (prueba rápida)
"""

from __future__ import annotations

import argparse
import json
import random
import time
from pathlib import Path

import numpy as np

DIR = Path(__file__).resolve().parent
DATOS = DIR / "datos"
RESULTADOS = DIR.parent / "resultados" / "vlm"
PREGUNTA = "Is this a {en}? Answer yes or no."


def veredicto(texto: str) -> str:
    """'si', 'no' o 'raro' a partir de la primera palabra de la respuesta."""
    palabra = texto.strip().lower().lstrip("\"'*.:-").split()[:1]
    palabra = palabra[0].strip(".,!") if palabra else ""
    return {"yes": "si", "no": "no"}.get(palabra, "raro")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--modelo", required=True, help="repositorio de Hugging Face o carpeta local")
    parser.add_argument("--nombre", help="nombre del fichero de resultados (por defecto, el del modelo)")
    parser.add_argument("--limite", type=int, help="solo N recortes al azar (prueba rápida)")
    parser.add_argument("--max-tokens", type=int, default=3)
    args = parser.parse_args()

    import mlx.core as mx
    from mlx_vlm import generate, load
    from mlx_vlm.prompt_utils import apply_chat_template
    from mlx_vlm.utils import load_config

    muestras = json.loads((DATOS / "manifiesto.json").read_text())["muestras"]
    if args.limite:
        muestras = random.Random(14).sample(muestras, args.limite)

    t0 = time.perf_counter()
    modelo, procesador = load(args.modelo)
    config = load_config(args.modelo)
    carga_s = time.perf_counter() - t0

    filas, tiempos = [], []
    for n, m in enumerate(muestras, 1):
        prompt = apply_chat_template(procesador, config, PREGUNTA.format(en=m["en"]), num_images=1)
        t = time.perf_counter()
        salida = generate(modelo, procesador, prompt, [str(DATOS / "recortes" / m["recorte"])],
                          max_tokens=args.max_tokens, temperature=0.0, verbose=False)
        tiempos.append((time.perf_counter() - t) * 1000)
        texto = salida.text if hasattr(salida, "text") else str(salida)
        filas.append({**{k: m[k] for k in ("objeto", "imagen", "verdad")}, "respuesta": texto.strip(),
                      "veredicto": veredicto(texto)})
        if n % 100 == 0:
            print(f"  {n}/{len(muestras)}", flush=True)

    verdad = np.array([f["verdad"] for f in filas])
    dice_si = np.array([f["veredicto"] == "si" for f in filas])
    tp, fn = int((verdad & dice_si).sum()), int((verdad & ~dice_si).sum())
    fp, tn = int((~verdad & dice_si).sum()), int((~verdad & ~dice_si).sum())
    resumen = {
        "modelo": args.modelo, "muestras": len(filas), "pregunta": PREGUNTA,
        "exactitud": round((tp + tn) / len(filas), 4),
        "conserva_aciertos": round(tp / max(tp + fn, 1), 4),
        "rechaza_alarmas": round(tn / max(tn + fp, 1), 4),
        "precision_antes": round(verdad.mean(), 4),
        "precision_despues": round(tp / max(tp + fp, 1), 4),
        "respuestas_raras": int(sum(f["veredicto"] == "raro" for f in filas)),
        "ms_mediana": round(float(np.median(tiempos)), 1),
        "ms_p95": round(float(np.percentile(tiempos, 95)), 1),
        "carga_s": round(carga_s, 2),
        "memoria_max_mb": round(mx.get_peak_memory() / 1e6, 1),
    }
    nombre = args.nombre or args.modelo.rstrip("/").split("/")[-1]
    if args.limite:
        nombre += f"-prueba{args.limite}"
    RESULTADOS.mkdir(parents=True, exist_ok=True)
    (RESULTADOS / f"{nombre}.json").write_text(json.dumps({"resumen": resumen, "respuestas": filas},
                                                          ensure_ascii=False, indent=1))
    print(json.dumps(resumen, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
