# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Evaluación técnica (V01): latencia por etapa, fotogramas por segundo y resistencia.

Entradas, todas generadas por la app:
  - métricas exportadas desde Ajustes → Evaluación (`metricas_*.json`, formato 1): una búsqueda por
    elemento, con un resumen de latencia por etapa (n, media, p50, p95 y máximo);
  - informes de la medición de resistencia (`resistencia_*.json`, argumento `-MedirResistencia`).

Uso:
  python3 evaluacion/v01/analizar_v01.py evaluacion/v01/datos/*.json [--desde 2026-11-24]
      [--salida evaluacion/v01/resultados]

Escribe `resultados.md` (tablas para la memoria) y, si hay informes de resistencia y matplotlib está
instalado, `resistencia.png`. Las búsquedas anteriores a `--desde` se descartan (las del 14 al 23 de
noviembre de 2026 contaban el tiempo en segundo plano).
"""
import argparse
import json
import statistics
from datetime import datetime, timezone
from pathlib import Path

ETAPAS = ["preparacion", "detector", "filtros", "fusion", "arbitro", "total", "obstaculos", "traduccion",
          "codificador", "vlm"]
LIMITE_TOTAL_P95_MS = 200  # RNF-03
MINIMO_DE_FOTOGRAMAS = 30  # una búsqueda con menos no da percentiles fiables


def fecha(texto):
    return datetime.fromisoformat(texto.replace("Z", "+00:00"))


def clasificar(rutas):
    """Separa los ficheros en búsquedas (sin repetir id) e informes de resistencia."""
    busquedas, informes = {}, []
    for ruta in rutas:
        datos = json.loads(Path(ruta).read_text(encoding="utf-8"))
        if "sesiones" in datos:
            for s in datos["sesiones"]:
                busquedas[s["id"]] = s
        elif "muestras" in datos:
            informes.append(datos)
        else:
            raise SystemExit(f"{ruta}: no es una exportación de métricas ni un informe de resistencia")
    return list(busquedas.values()), informes


def latencias(sesion):
    """{etapa: datos del resumen} de una búsqueda."""
    return {e["datos"]["etapa"]: e["datos"] for e in sesion["eventos"] if e["tipo"] == "latencia"}


def resumen_de_etapas(busquedas):
    """Por etapa: búsquedas con datos, fotogramas, mediana de las medianas y peor p95 y máximo.

    La app guarda un resumen por búsqueda y no cada fotograma, así que el percentil 95 global no se
    puede calcular: se da el peor de los p95 de las búsquedas, que es una cota superior prudente.
    """
    filas = {}
    for etapa in ETAPAS:
        datos = [l[etapa] for l in map(latencias, busquedas)
                 if etapa in l and (etapa not in ("total", "detector") or l[etapa]["n"] >= MINIMO_DE_FOTOGRAMAS)]
        if not datos:
            continue
        filas[etapa] = {
            "busquedas": len(datos),
            "n": sum(d["n"] for d in datos),
            "p50": statistics.median(d["p50_ms"] for d in datos),
            "p95_mediana": statistics.median(d["p95_ms"] for d in datos),
            "p95_peor": max(d["p95_ms"] for d in datos),
            "maximo": max(d["max_ms"] for d in datos),
        }
    return filas


def resumen_de_resistencia(informe):
    muestras = informe["muestras"]
    tramos = [m for m in muestras if m.get("fps") is not None]
    orden = ["nominal", "fair", "serious", "critical"]
    peor = max((m["estado_termico"] for m in muestras), key=lambda e: orden.index(e) if e in orden else -1)
    bateria = None
    if len(muestras) >= 2 and not any(m["enchufado"] for m in muestras):
        a, b = muestras[0].get("bateria"), muestras[-1].get("bateria")
        segundos = muestras[-1]["segundo"] - muestras[0]["segundo"]
        if a is not None and b is not None and segundos > 0:
            bateria = (a - b) * 100 * 3600 / segundos
    caida = None
    if len(tramos) >= 3:
        n = max(1, len(tramos) // 3)
        inicial = statistics.mean(m["fps"] for m in tramos[:n])
        final = statistics.mean(m["fps"] for m in tramos[-n:])
        caida = final / inicial if inicial > 0 else None
    p95 = [m["total_p95_ms"] for m in tramos if m.get("total_p95_ms") is not None]
    return {
        "dispositivo": informe["dispositivo"], "sistema": informe["sistema"], "version": informe["version_app"],
        "minutos": muestras[-1]["segundo"] / 60 if muestras else 0,
        "fps_medio": statistics.mean(m["fps"] for m in tramos) if tramos else None,
        "fps_minimo": min((m["fps"] for m in tramos), default=None),
        "fps_final_inicial": caida, "peor_termico": peor, "bateria_por_hora": bateria,
        "total_p95_peor": max(p95, default=None),
        "memoria_maxima": max(m["memoria_mb"] for m in muestras) if muestras else None,
        "enchufado": any(m["enchufado"] for m in muestras),
    }


def num(valor, decimales=1):
    return "n/d" if valor is None else f"{valor:.{decimales}f}".replace(".", ",")


def informe_md(busquedas, informes, desde):
    lineas = ["# Resultados de la evaluación técnica (V01)", "",
              f"Generado el {datetime.now(timezone.utc):%Y-%m-%d} por `analizar_v01.py`; no editar a mano.", ""]
    lineas += ["## Latencia por etapa", ""]
    etapas = resumen_de_etapas(busquedas)
    if etapas:
        aviso = f" desde el {desde:%Y-%m-%d}" if desde else ""
        lineas += [f"{len(busquedas)} búsquedas{aviso}. Tiempos en ms; «total» va de la captura del fotograma a la "
                   "decisión del árbitro (no incluye el retardo del motor háptico ni del altavoz).", "",
                   "| Etapa | Búsquedas | Medidas | Mediana de p50 | Mediana de p95 | Peor p95 | Máximo |",
                   "|---|--:|--:|--:|--:|--:|--:|"]
        for etapa, f in etapas.items():
            lineas.append(f"| {etapa} | {f['busquedas']} | {f['n']} | {num(f['p50'])} | {num(f['p95_mediana'])} | "
                          f"{num(f['p95_peor'])} | {num(f['maximo'])} |")
        if "total" in etapas:
            cumple = etapas["total"]["p95_peor"] < LIMITE_TOTAL_P95_MS
            lineas += ["", f"RNF-03 (p95 del total < {LIMITE_TOTAL_P95_MS} ms): "
                           f"**{'se cumple' if cumple else 'NO se cumple'}** en la peor búsqueda "
                           f"({num(etapas['total']['p95_peor'])} ms)."]
        fps = [s["fps_medio"] for s in busquedas if s.get("fps_medio") is not None and s["duracion_ms"] >= 5000]
        if fps:
            lineas += ["", f"Fotogramas analizados por segundo (búsquedas de 5 s o más, n = {len(fps)}): mediana "
                           f"{num(statistics.median(fps))}, mínimo {num(min(fps))}, máximo {num(max(fps))}."]
    else:
        lineas.append("Sin búsquedas con latencias.")
    lineas += ["", "## Resistencia", ""]
    if informes:
        lineas += ["| Dispositivo | iOS | Minutos | fot/s medio | fot/s mínimo | Final / inicial | Peor estado térmico | "
                   "Batería (puntos/h) | Peor p95 del total (ms) | Memoria máx. (MB) |",
                   "|---|---|--:|--:|--:|--:|---|--:|--:|--:|"]
        for i in sorted(informes, key=lambda i: i["inicio"]):
            r = resumen_de_resistencia(i)
            bateria = "enchufado" if r["enchufado"] else num(r["bateria_por_hora"])
            lineas.append(f"| {r['dispositivo']} | {r['sistema']} | {num(r['minutos'], 0)} | {num(r['fps_medio'])} | "
                          f"{num(r['fps_minimo'])} | {num(r['fps_final_inicial'], 2)} | {r['peor_termico']} | {bateria} | "
                          f"{num(r['total_p95_peor'])} | {num(r['memoria_maxima'], 0)} |")
    else:
        lineas.append("Sin informes de resistencia.")
    return "\n".join(lineas) + "\n"


def figura(informes, ruta):
    try:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
    except ImportError:
        return False
    fig, (a, b) = plt.subplots(1, 2, figsize=(8, 3))
    for i in informes:
        tramos = [m for m in i["muestras"] if m.get("fps") is not None]
        minutos = [m["segundo"] / 60 for m in tramos]
        a.plot(minutos, [m["fps"] for m in tramos], label=i["dispositivo"])
        b.plot(minutos, [m.get("total_p95_ms") for m in tramos], label=i["dispositivo"])
    a.set_xlabel("Minutos"); a.set_ylabel("Fotogramas por segundo"); a.set_ylim(bottom=0); a.legend(frameon=False)
    b.set_xlabel("Minutos"); b.set_ylabel("p95 del total (ms)"); b.set_ylim(bottom=0)
    b.axhline(LIMITE_TOTAL_P95_MS, color="gray", linestyle="--", linewidth=0.8)
    for eje in (a, b):
        eje.spines[["top", "right"]].set_visible(False)
    fig.tight_layout()
    fig.savefig(ruta, dpi=300)
    return True


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("ficheros", nargs="+")
    p.add_argument("--desde", type=lambda t: datetime.fromisoformat(t).replace(tzinfo=timezone.utc))
    p.add_argument("--salida", type=Path, default=Path(__file__).parent / "resultados")
    args = p.parse_args()
    busquedas, informes = clasificar(args.ficheros)
    if args.desde:
        busquedas = [s for s in busquedas if fecha(s["inicio"]) >= args.desde]
    args.salida.mkdir(parents=True, exist_ok=True)
    (args.salida / "resultados.md").write_text(informe_md(busquedas, informes, args.desde), encoding="utf-8")
    print(f"{len(busquedas)} búsquedas, {len(informes)} informes de resistencia → {args.salida / 'resultados.md'}")
    if informes and figura(informes, args.salida / "resistencia.png"):
        print(f"figura → {args.salida / 'resistencia.png'}")


if __name__ == "__main__":
    main()
