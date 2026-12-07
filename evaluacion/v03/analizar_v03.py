# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Evaluación de la distancia, la dirección, el ancla y el aviso de obstáculos (V03).

Lee las tres hojas de medidas apuntadas a mano (distancia.csv, ancla.csv y obstaculos.csv; ver
README.md) y escribe resultados/resultados.md con las tablas y el veredicto de los criterios de
RF-03 y RF-06.

Uso: python3 evaluacion/v03/analizar_v03.py evaluacion/v03/datos [--salida evaluacion/v03/resultados]
"""
import argparse
import csv
import statistics
from pathlib import Path

TRAMOS = [(0.3, 1.0), (1.0, 2.0), (2.0, 3.0)]
ERROR_ABSOLUTO_M, ERROR_RELATIVO = 0.05, 0.10          # RF-03: ≤ 5 cm o ≤ 10 %
TASA_DIRECCION, SEGUNDOS_ANCLA = 0.90, 10              # RF-03
DISTANCIA_AVISO_M, TASA_AVISO = 1.0, 0.90              # RF-06


def numero(texto):
    texto = (texto or "").strip().replace(",", ".")
    return float(texto) if texto else None


def leer(ruta):
    with open(ruta, encoding="utf-8-sig", newline="") as f:
        return [{k: (v or "").strip() for k, v in fila.items()} for fila in csv.DictReader(f, delimiter=";")]


def dentro_de_tolerancia(real, medida):
    error = abs(medida - real)
    return error <= ERROR_ABSOLUTO_M + 1e-9 or error <= ERROR_RELATIVO * real + 1e-9


def distancia(filas):
    """Error de distancia y aciertos de dirección; una fila sin medida de la app cuenta como no localizada."""
    medidas = [(numero(f["distancia_real_m"]), numero(f["distancia_app_m"]), f["lado_real"].lower(),
                f["direccion_app"].lower()) for f in filas if numero(f["distancia_real_m"]) is not None]
    localizadas = [m for m in medidas if m[1] is not None]
    errores = [abs(a - r) for r, a, _, _ in localizadas]
    con_direccion = [m for m in localizadas if m[3]]
    por_tramo = []
    for i, (a, b) in enumerate(TRAMOS):
        ultimo = i == len(TRAMOS) - 1
        grupo = [(r, m) for r, m, _, _ in localizadas if a <= r < b or (ultimo and r == b)]
        if grupo:
            por_tramo.append({"tramo": (a, b), "n": len(grupo),
                              "error_medio": statistics.mean(abs(m - r) for r, m in grupo),
                              "error_maximo": max(abs(m - r) for r, m in grupo),
                              "error_relativo_medio": statistics.mean(abs(m - r) / r for r, m in grupo),
                              "sesgo": statistics.mean(m - r for r, m in grupo)})
    return {
        "n": len(medidas), "localizadas": len(localizadas),
        "error_medio": statistics.mean(errores) if errores else None,
        "error_maximo": max(errores, default=None),
        "en_tolerancia": (sum(dentro_de_tolerancia(r, a) for r, a, _, _ in localizadas) / len(localizadas)
                          if localizadas else None),
        "direccion_correcta": (sum(lado == dicho for _, _, lado, dicho in con_direccion) / len(con_direccion)
                               if con_direccion else None),
        "n_direccion": len(con_direccion), "por_tramo": por_tramo,
    }


def ancla(filas):
    def grupo(tipo):
        return [numero(f["segundos"]) for f in filas if f["tipo"].lower() == tipo and numero(f["segundos"]) is not None]
    sostenido, destello = grupo("sostenido"), grupo("destello")
    direcciones = [f["direccion_correcta"].lower() for f in filas
                   if f["tipo"].lower() == "sostenido" and f["direccion_correcta"]]
    return {
        "sostenido": sostenido, "destello": destello,
        "sostenido_minimo": min(sostenido, default=None),
        "sostenido_mediana": statistics.median(sostenido) if sostenido else None,
        "destello_maximo": max(destello, default=None),
        "destello_mediana": statistics.median(destello) if destello else None,
        "direccion_correcta": (sum(d in ("si", "sí") for d in direcciones) / len(direcciones)) if direcciones else None,
    }


def obstaculos(filas):
    """Avisos al avanzar (una fila por aviso; sin distancia = no sonó) y pruebas de fallo seguro."""
    def avisos(nivel):
        return [numero(f["distancia_real_m"]) for f in filas if f["aviso"].lower() == nivel]
    precaucion, peligro = avisos("precaucion"), avisos("peligro")
    # Avance avisado: sonó algún aviso antes de llegar al obstáculo.
    pruebas = {}
    for f in filas:
        if f["aviso"].lower() in ("precaucion", "peligro"):
            pruebas.setdefault(f["prueba"], []).append(numero(f["distancia_real_m"]))
    avisadas = sum(any(d is not None for d in ds) for ds in pruebas.values())
    seguro = [f["resultado_app"].lower() for f in filas if f["aviso"].lower() == "fallo_seguro" and f["resultado_app"]]

    def resumen(lista):
        con = [d for d in lista if d is not None]
        return {"n": len(lista), "sonaron": len(con), "media": statistics.mean(con) if con else None,
                "minimo": min(con, default=None), "maximo": max(con, default=None)}
    return {"precaucion": resumen(precaucion), "peligro": resumen(peligro),
            "avances": len(pruebas), "avances_avisados": avisadas,
            "tasa_aviso": avisadas / len(pruebas) if pruebas else None,
            "fallo_seguro": len(seguro), "camino_libre": sum(r == "libre" for r in seguro)}


def n(v, d=2, pct=False):
    if v is None:
        return "n/d"
    return (f"{v * 100:.0f} %" if pct else f"{v:.{d}f}").replace(".", ",")


def veredicto(cumple):
    return "n/d" if cumple is None else "**se cumple**" if cumple else "**NO se cumple**"


def informe(d, a, o):
    L = ["# Resultados de la evaluación de distancia y obstáculos (V03)", "",
         "Generado por `analizar_v03.py` a partir de las hojas de medidas; no editar a mano.", ""]
    if d:
        L += ["## Distancia y dirección (RF-03)", "",
              f"{d['n']} medidas, {d['localizadas']} con el objeto localizado.", "",
              "| Tramo (m) | Medidas | Error medio (cm) | Error máximo (cm) | Error relativo medio | Sesgo (cm) |",
              "|---|--:|--:|--:|--:|--:|"]
        for t in d["por_tramo"]:
            L.append(f"| {n(t['tramo'][0], 1)}–{n(t['tramo'][1], 1)} | {t['n']} | {n(t['error_medio'] * 100, 1)} | "
                     f"{n(t['error_maximo'] * 100, 1)} | {n(t['error_relativo_medio'], pct=True)} | {n(t['sesgo'] * 100, 1)} |")
        L += ["", f"- Medidas dentro de la tolerancia (≤ 5 cm o ≤ 10 %): {n(d['en_tolerancia'], pct=True)}. Criterio: "
                  f"{veredicto(None if d['en_tolerancia'] is None else d['en_tolerancia'] >= 1 - 1e-9)} si son todas.",
              f"- Dirección correcta: {n(d['direccion_correcta'], pct=True)} de {d['n_direccion']} medidas. Criterio ≥ 90 %: "
              f"{veredicto(None if d['direccion_correcta'] is None else d['direccion_correcta'] >= TASA_DIRECCION)}.", ""]
    if a:
        L += ["## Ancla y recuerdo (RF-03)", "",
              f"- Objeto visto de forma sostenida ({len(a['sostenido'])} medidas): se sigue indicando una mediana de "
              f"{n(a['sostenido_mediana'], 1)} s y un mínimo de {n(a['sostenido_minimo'], 1)} s fuera del encuadre. Criterio ≥ 10 s: "
              f"{veredicto(None if a['sostenido_minimo'] is None else a['sostenido_minimo'] >= SEGUNDOS_ANCLA)}.",
              f"- Dirección correcta mientras se guía con el recuerdo: {n(a['direccion_correcta'], pct=True)}.",
              f"- Destello ({len(a['destello'])} medidas): se olvida en una mediana de {n(a['destello_mediana'], 1)} s "
              f"(máximo {n(a['destello_maximo'], 1)} s).", ""]
    if o:
        L += ["## Aviso de obstáculos (RF-06)", "",
              "| Aviso | Pruebas | Sonó | Distancia real media (m) | Mínima (m) | Máxima (m) |", "|---|--:|--:|--:|--:|--:|"]
        for nivel, texto in (("precaucion", "Precaución (diseño: 1 m)"), ("peligro", "Peligro (diseño: 0,5 m)")):
            r = o[nivel]
            L.append(f"| {texto} | {r['n']} | {r['sonaron']} | {n(r['media'])} | {n(r['minimo'])} | {n(r['maximo'])} |")
        L += ["", f"- Avances con algún aviso antes de llegar al obstáculo: {o['avances_avisados']} de {o['avances']} "
                  f"({n(o['tasa_aviso'], pct=True)}). Criterio ≥ 90 %: "
                  f"{veredicto(None if o['tasa_aviso'] is None else o['tasa_aviso'] >= TASA_AVISO)}.",
              f"- Fallo seguro: {o['camino_libre']} casos de «camino libre» en {o['fallo_seguro']} pruebas con la cámara tapada o "
              f"apuntando al suelo. Criterio 0 casos: {veredicto(None if not o['fallo_seguro'] else o['camino_libre'] == 0)}.", ""]
    return "\n".join(L)


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("carpeta", type=Path)
    p.add_argument("--salida", type=Path, default=Path(__file__).parent / "resultados")
    args = p.parse_args()

    def hoja(nombre, funcion):
        ruta = args.carpeta / nombre
        return funcion(leer(ruta)) if ruta.exists() else None
    texto = informe(hoja("distancia.csv", distancia), hoja("ancla.csv", ancla), hoja("obstaculos.csv", obstaculos))
    args.salida.mkdir(parents=True, exist_ok=True)
    (args.salida / "resultados.md").write_text(texto, encoding="utf-8")
    print(f"→ {args.salida / 'resultados.md'}")


if __name__ == "__main__":
    main()
