# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""D03 — Genera el diccionario de la app (consultas.json v2) a partir de objetos.csv.

Para cada objeto calcula el vector de consulta de YOLOE-26 L (codificador MobileCLIP2-B + RepRTA,
`get_text_pe` de Ultralytics, normalizado) como media de sus formulaciones en inglés, y escribe en
app/BuscaObjetos/Generado/consultas.json (no se versiona: los vectores salen de pesos con licencia
apple-amlr, solo investigación) el formato que lee DiccionarioDeConsultas en Swift:

  {"id", "categoria", "es": [nombres y plurales], "en", "vector": [512], "umbral", "tamano": [min, max]}

El umbral de cada objeto sale de umbrales.csv (D04, modelos/calibrar_umbrales.py); los objetos sin
calibrar llevan el umbral por defecto de ese fichero (fila «_por_defecto»). Si umbrales.csv no
existe se usa un umbral común (--umbral), como antes de D04.

Además deja en modelos/resultados/diccionario.json (sí se versiona; sin vectores) un informe:
recuento por categoría, objetos sin datos de calibración, error de redondear los vectores y los
pares de objetos con vectores más parecidos (candidatos a confundirse entre sí).

Uso: poc/.venv/bin/python modelos/diccionario/generar_diccionario.py [--umbral 0.25] [--formulaciones todas]
"""

from __future__ import annotations

import argparse
import json
import sys
from collections import Counter
from pathlib import Path

import numpy as np

DIR = Path(__file__).resolve().parent
RAIZ = DIR.parent.parent
sys.path.insert(0, str(RAIZ / "benchmark"))
sys.path.insert(0, str(DIR))
from precision_coco_lvis import cargar_modelo  # noqa: E402
import diccionario  # noqa: E402

UMBRALES = DIR / "umbrales.csv"
ID_POR_DEFECTO = "_por_defecto"
DESTINO = RAIZ / "app" / "BuscaObjetos" / "Generado" / "consultas.json"
INFORME = RAIZ / "modelos" / "resultados" / "diccionario.json"
PARES_SIMILARES = 25


def leer_umbrales(ruta: Path = UMBRALES) -> tuple[dict[str, float], float | None, dict[str, str]]:
    """{id: umbral}, umbral por defecto y {id: origen} de umbrales.csv (vacíos si no existe)."""
    if not ruta.exists():
        return {}, None, {}
    import csv
    with ruta.open(encoding="utf-8", newline="") as f:
        filas = list(csv.DictReader(f, delimiter=";"))
    por_defecto = next(float(f["umbral"]) for f in filas if f["id"] == ID_POR_DEFECTO)
    return ({f["id"]: float(f["umbral"]) for f in filas if f["id"] != ID_POR_DEFECTO}, por_defecto,
            {f["id"]: f["origen"] for f in filas if f["id"] != ID_POR_DEFECTO})


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--umbral", type=float, default=0.25, help="umbral común si no hay umbrales.csv (D04)")
    parser.add_argument("--formulaciones", choices=["todas", "primera"], default="todas",
                        help="promediar todas las formulaciones en inglés o usar solo la primera")
    parser.add_argument("--decimales", type=int, default=5)
    args = parser.parse_args()

    objetos = diccionario.cargar()
    errores = diccionario.validar(objetos, diccionario.categorias_lvis(), diccionario.categorias_coco())
    if errores:
        sys.exit("objetos.csv tiene errores:\n  " + "\n  ".join(errores))

    umbrales, umbral_por_defecto, origen = leer_umbrales()
    if umbral_por_defecto is None:
        umbral_por_defecto = args.umbral
        print(f"Sin {UMBRALES.name}: umbral común {args.umbral} (provisional, falta D04)")

    _, vector = cargar_modelo("yoloe-26l")
    vectores = []
    for o in objetos:
        textos = o.en if args.formulaciones == "todas" else o.en[:1]
        vectores.append(vector(textos).numpy().astype(np.float64).ravel())
    v = np.stack(vectores)
    redondeados = np.round(v, args.decimales)
    coseno_redondeo = (np.sum(v * redondeados, 1) / np.linalg.norm(redondeados, axis=1)).min()

    entradas = [{"id": o.id, "categoria": o.categoria, "es": o.nombres, "en": o.en[0],
                 "vector": redondeados[i].tolist(), "umbral": umbrales.get(o.id, umbral_por_defecto),
                 "tamano": list(o.tamano)}
                for i, o in enumerate(objetos)]
    DESTINO.parent.mkdir(parents=True, exist_ok=True)
    DESTINO.write_text(json.dumps(entradas, ensure_ascii=False, separators=(",", ":")))

    similitud = v @ v.T
    np.fill_diagonal(similitud, -1)
    i, j = np.triu_indices(len(objetos), 1)
    orden = np.argsort(-similitud[i, j])[:PARES_SIMILARES]
    vecino = similitud.argmax(1)
    informe = {
        "objetos": len(objetos),
        "nombres_es": sum(len(o.nombres) for o in objetos),
        "plurales_generados": sum(len(o.nombres) - len(o.es) for o in objetos),
        "por_categoria": dict(Counter(o.categoria for o in objetos).most_common()),
        "con_coco": sum(1 for o in objetos if o.coco),
        "con_lvis": sum(1 for o in objetos if o.lvis),
        "sin_datos_de_calibracion": [o.id for o in objetos if not o.coco and not o.lvis],
        "formulaciones": args.formulaciones,
        "objetos_con_varias_formulaciones": sum(1 for o in objetos if len(o.en) > 1),
        "umbral_por_defecto": umbral_por_defecto,
        "umbrales": "calibrados (D04, umbrales.csv)" if umbrales else "comunes (provisional)",
        "objetos_por_origen_del_umbral": dict(Counter(origen.get(o.id, "comun") for o in objetos)),
        "decimales": args.decimales,
        "coseno_minimo_tras_redondear": round(float(coseno_redondeo), 8),
        "bytes_json": DESTINO.stat().st_size,
        "similitud_vecino_mas_cercano": {
            "mediana": round(float(np.median(similitud.max(1))), 4),
            "minima": round(float(similitud.max(1).min()), 4),
            "maxima": round(float(similitud.max(1).max()), 4),
        },
        "pares_mas_parecidos": [
            {"a": objetos[i[k]].id, "b": objetos[j[k]].id, "coseno": round(float(similitud[i[k], j[k]]), 4)}
            for k in orden],
        "vecino_mas_cercano": {o.id: [objetos[vecino[n]].id, round(float(similitud[n, vecino[n]]), 4)]
                               for n, o in enumerate(objetos)},
    }
    INFORME.write_text(json.dumps(informe, indent=2, ensure_ascii=False))
    print(f"{len(entradas)} objetos, {informe['nombres_es']} nombres en español "
          f"({informe['plurales_generados']} plurales generados) -> {DESTINO} ({informe['bytes_json'] / 1024:.0f} KB)")
    print(f"Coseno mínimo tras redondear a {args.decimales} decimales: {coseno_redondeo:.8f}")
    print("Pares más parecidos:", ", ".join(f"{p['a']}~{p['b']} {p['coseno']:.3f}" for p in informe["pares_mas_parecidos"][:8]))


if __name__ == "__main__":
    main()
