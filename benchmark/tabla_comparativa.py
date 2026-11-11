# SPDX-License-Identifier: AGPL-3.0-only
"""T03 — Reúne precisión, tamaño y latencia en una tabla comparativa y una figura.

Proyecto desarrollado como parte del Trabajo de Fin de Estudios del
Grado en Ingeniería Informática de UNIR.

Lee benchmark/resultados/{precision_*.json, exportacion_coreml.json, latencia_*.json} y escribe
  - benchmark/resultados/tabla_comparativa.md  (tablas para la memoria)
  - benchmark/resultados/precision_latencia.png (AP50 frente a latencia en el dispositivo de referencia)

Los JSON de la app iOS (latencia_iPhone15,3_*.json, latencia_iPad13,*_*.json…) se copian a
benchmark/resultados/ a mano o con `xcrun devicectl device copy from` (ver README).

Uso: poc/.venv/bin/python benchmark/tabla_comparativa.py
"""

from __future__ import annotations

import json
from pathlib import Path

from precision_coco_lvis import CANDIDATOS, RESULTADOS

FAMILIAS = {
    "yolov8": ("YOLO-World v2", "CLIP ViT-B/32", "#2a78d6", "o"),
    "yoloe-11": ("YOLOE-11", "MobileCLIP-B(LT)", "#eb6834", "s"),
    "yoloe-26": ("YOLOE-26", "MobileCLIP2-B", "#1baf7a", "^"),
}
NOMBRES_DISPOSITIVO = {"iPhone15,3": "iPhone 14 Pro Max", "iPad13,4": "iPad Pro 11\" M1",
                       "iPad13,5": "iPad Pro 11\" M1", "iPad13,8": "iPad Pro 12,9\" M1",
                       "iPad13,9": "iPad Pro 12,9\" M1", "iPad13,10": "iPad Pro 12,9\" M1",
                       "iPad13,11": "iPad Pro 12,9\" M1", "iPad13,6": "iPad Pro 11\" M1",
                       "iPad13,7": "iPad Pro 11\" M1"}


def familia(nombre: str):
    return next(v for k, v in FAMILIAS.items() if nombre.startswith(k))


def cargar_latencias() -> dict[str, dict]:
    """{etiqueta dispositivo: {(modelo, unidades, ruta): medida}}.

    Si un dispositivo tiene varias pasadas (orden directo e inverso, para compensar el
    calentamiento), cada valor es la media de las pasadas.
    """
    pasadas: dict[str, list[dict]] = {}
    for ruta in sorted(RESULTADOS.glob("latencia_*.json")):
        d = json.loads(ruta.read_text())
        etiqueta = NOMBRES_DISPOSITIVO.get(d["dispositivo"], d["dispositivo"])
        pasadas.setdefault(etiqueta, []).append({(m["modelo"], m["unidades"], m["ruta"]): m for m in d["medidas"]})
    salida = {}
    for etiqueta, lista in pasadas.items():
        salida[etiqueta] = {}
        for clave in lista[0]:
            medidas = [p[clave] for p in lista if clave in p]
            media = {k: round(sum(m[k] for m in medidas) / len(medidas), 2)
                     for k in ("cargaMs", "primeraMs", "medianaMs", "p90Ms", "mediaMs", "minimoMs")}
            media["pasadas"] = len(medidas)
            salida[etiqueta][clave] = media
    return salida


def main() -> None:
    precision = {n: json.loads((RESULTADOS / f"precision_{n}.json").read_text())
                 for n in CANDIDATOS if (RESULTADOS / f"precision_{n}.json").exists()}
    exportacion = json.loads((RESULTADOS / "exportacion_coreml.json").read_text())
    latencias = cargar_latencias()
    dispositivos = sorted(latencias, key=lambda e: ("iPhone" not in e, "iPad" not in e, e))

    lineas = ["# T03 — Tabla comparativa de detectores", "",
              "Generado por `benchmark/tabla_comparativa.py`. Precisión: partición de evaluación de "
              "COCO/LVIS (T01), una consulta por pasada, PyTorch FP32 a 640 px. Latencia: Core ML FP16, "
              "mediana de 100 inferencias tras 10 de calentamiento, `computeUnits = .all` "
              "(solo el modelo, sin NMS).", "",
              "## Resumen", ""]
    cab = ["Modelo", "Codificador de texto", "Core ML (MB)", "mAP50", "mAP50:95", "R@100"]
    cab += [f"ms {d}" for d in dispositivos]
    lineas += ["| " + " | ".join(cab) + " |", "|" + "---|" * len(cab)]
    for n in CANDIDATOS:
        fam, texto, _, _ = familia(n)
        p = precision.get(n)
        fila = [n, texto, f"{exportacion[n]['tamano_mb']:.0f}" if n in exportacion else "—",
                f"{p['mAP50']:.3f}" if p else "—", f"{p['mAP50_95']:.3f}" if p else "—",
                f"{p['mR100_50']:.3f}" if p else "—"]
        for d in dispositivos:
            m = latencias[d].get((n, "all", "modelo"))
            fila.append(f"{m['medianaMs']:.1f}" if m else "—")
        lineas.append("| " + " | ".join(fila) + " |")

    for d in dispositivos:
        lineas += ["", f"## Latencia en {d} (ms, mediana / p90)", "",
                   "| Modelo | all | Neural Engine | GPU | Vision + fotograma ARKit | Carga (ms) | 1.ª inferencia (ms) |",
                   "|---|---|---|---|---|---|---|"]
        for n in CANDIDATOS:
            celdas = []
            for u, r in [("all", "modelo"), ("cpuAndNeuralEngine", "modelo"), ("cpuAndGPU", "modelo"), ("all", "vision")]:
                m = latencias[d].get((n, u, r))
                celdas.append(f"{m['medianaMs']:.1f} / {m['p90Ms']:.1f}" if m else "—")
            m = latencias[d].get((n, "all", "modelo"))
            celdas += [f"{m['cargaMs']:.0f}" if m else "—", f"{m['primeraMs']:.0f}" if m else "—"]
            lineas.append(f"| {n} | " + " | ".join(celdas) + " |")

    if precision:
        objetos = list(next(iter(precision.values()))["objetos"])
        lineas += ["", "## AP50 por objeto", "",
                   "| Objeto | Positivas | " + " | ".join(precision) + " |",
                   "|---|---|" + "---|" * len(precision)]
        for o in objetos:
            primero = next(iter(precision.values()))["objetos"][o]
            mejor = max(p["objetos"][o]["AP50"] for p in precision.values())
            celdas = []
            for p in precision.values():
                v = p["objetos"][o]["AP50"]
                celdas.append(f"**{v:.3f}**" if v == mejor else f"{v:.3f}")
            lineas.append(f"| {o} | {primero['positivas']} | " + " | ".join(celdas) + " |")

    (RESULTADOS / "tabla_comparativa.md").write_text("\n".join(lineas) + "\n")
    print("\n".join(lineas))
    figura(precision, latencias, dispositivos)


def figura(precision, latencias, dispositivos) -> None:
    """AP50 frente a latencia en el dispositivo de referencia (el iPhone si ya está medido)."""
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    if not precision or not dispositivos:
        return
    ref = dispositivos[0]
    fig, ax = plt.subplots(figsize=(6.3, 3.9), dpi=200)
    fig.patch.set_facecolor("#fcfcfb")
    ax.set_facecolor("#fcfcfb")
    for clave, (fam, _, color, marcador) in FAMILIAS.items():
        xs, ys, etiquetas = [], [], []
        for n in CANDIDATOS:
            m = latencias[ref].get((n, "all", "modelo"))
            if n.startswith(clave) and n in precision and m:
                xs.append(m["medianaMs"]); ys.append(precision[n]["mAP50"]); etiquetas.append(n[-1].upper()
                                                                                                if "world" not in n else n[6].upper())
        if not xs:
            continue
        ax.plot(xs, ys, color=color, linewidth=2, marker=marcador, markersize=8, label=fam,
                markeredgecolor="#fcfcfb", markeredgewidth=2)
        for x, y, e in zip(xs, ys, etiquetas):
            ax.annotate(e, (x, y), textcoords="offset points", xytext=(6, -10), fontsize=8, color="#52514e")
    ax.set_xlabel(f"Latencia del detector en {ref} (ms, mediana, Core ML FP16)", color="#52514e")
    ax.set_ylabel("mAP50 (objetos del diccionario)", color="#52514e")
    for lado in ("top", "right"):
        ax.spines[lado].set_visible(False)
    for lado in ("left", "bottom"):
        ax.spines[lado].set_color("#c3c2b7")
    ax.tick_params(colors="#52514e")
    ax.grid(color="#e8e7e2", linewidth=0.6)
    ax.legend(frameon=False, loc="lower right")
    fig.tight_layout()
    fig.savefig(RESULTADOS / "precision_latencia.png", facecolor=fig.get_facecolor())


if __name__ == "__main__":
    main()
