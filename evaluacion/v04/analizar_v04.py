# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Análisis estadístico y gráficas de la evaluación (V04).

Reúne lo medido en V01 (rendimiento en el iPhone), V02 (detección con datos públicos), V03 (distancia
y obstáculos) y V05 (escenarios de búsqueda) y escribe `resultados/resultados.md` y las figuras del
capítulo de evaluación. Lo que no tiene datos se dice en el informe; no se rellena con nada.

Uso (desde la raíz del repositorio):
  python3 evaluacion/v04/analizar_v04.py [--metricas evaluacion/v05/datos/*.json]
      [--intentos evaluacion/v05/datos/intentos.csv] [--desde 2026-11-24] [--salida evaluacion/v04/resultados]

Entradas:
  - `evaluacion/v02/resultados/deteccion.json` (lo escribe `evaluar_deteccion.py`);
  - `evaluacion/v01/datos/*.json`: informes de resistencia de la app;
  - `evaluacion/v03/datos/*.csv`: hojas de medidas con cinta métrica;
  - `--metricas`: exportaciones de Ajustes → Evaluación con las búsquedas de los escenarios;
  - `--intentos`: hoja apuntada a mano, una fila por intento (plantilla en `plantillas/intentos.csv`).
"""
import argparse
import csv
import json
import statistics
import sys
from datetime import datetime
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from estadistica import (fisher_exacto, mediana_bootstrap, permutacion_de_medianas, spearman,  # noqa: E402
                         wilson)

RAIZ = Path(__file__).resolve().parents[2]
ESCENARIOS = {1: "Guiado de la app", 2: "Descripción puntual", 3: "Objetos parecidos, con comprobación",
              4: "Objetos parecidos, sin comprobación"}
COMPARACIONES = [(1, 2), (3, 4)]
BUSQUEDAS_DE_OE9 = 60
ORDEN_TERMICO = ["nominal", "fair", "serious", "critical"]
MINIMO_DE_VIDEOS = 10  # un objeto de ORBIT con menos vídeos no se dibuja: su intervalo no dice nada


def es(numero, decimales=1):
    return "n/d" if numero is None else f"{numero:.{decimales}f}".replace(".", ",")


def pct(proporcion, decimales=0):
    return "n/d" if proporcion is None else es(100 * proporcion, decimales) + " %"


def tabla(cabecera, filas, derecha=()):
    lineas = ["| " + " | ".join(cabecera) + " |",
              "|" + "|".join("--:" if i in derecha else "---" for i in range(len(cabecera))) + "|"]
    return "\n".join(lineas + ["| " + " | ".join(str(c) for c in f) + " |" for f in filas])


# ---------------------------------------------------------------- detección (V02)

def deteccion_orbit(datos):
    """Por objeto de ORBIT: vídeos, proporción localizada y su intervalo de Wilson, de más a menos."""
    filas = []
    for clave, o in datos["orbit"]["objetos"].items():
        n = o["videos"]
        k = round(o["videos_localizados"] * n)
        inf, sup = wilson(k, n)
        filas.append({"clave": clave, "nombre": o["nombre"], "videos": n, "localizados": k, "proporcion": k / n,
                      "inferior": inf, "superior": sup, "erroneas": round(o["videos_primera_erronea"] * n),
                      "exhaustividad": o["exhaustividad_fotograma"]})
    return sorted(filas, key=lambda f: -f["proporcion"])


def brecha_de_dominio(datos):
    """Objetos presentes en los dos conjuntos: exhaustividad por imagen en COCO/LVIS y por fotograma en ORBIT."""
    coco = datos["coco_lvis"]["objetos"]
    pares = [{"nombre": o["nombre"], "videos": o["videos"], "coco": coco[c]["calibrado"]["exhaustividad"],
              "orbit": o["exhaustividad_fotograma"]}
             for c, o in datos["orbit"]["objetos"].items() if c in coco]
    rho = spearman([p["coco"] for p in pares], [p["orbit"] for p in pares])
    return sorted(pares, key=lambda p: p["coco"] - p["orbit"], reverse=True), rho


def distribucion_coco(datos):
    """Exhaustividad y alarmas por objeto (umbral calibrado) y cuartiles de la exhaustividad."""
    objetos = [{"nombre": o["nombre"], "exhaustividad": o["calibrado"]["exhaustividad"],
                "alarmas": o["calibrado"]["alarmas"]} for o in datos["coco_lvis"]["objetos"].values()]
    objetos.sort(key=lambda o: o["exhaustividad"])
    q = statistics.quantiles([o["exhaustividad"] for o in objetos], n=4)
    return objetos, q


# ---------------------------------------------------------------- rendimiento (V01)

def resumen_de_resistencia(informe):
    """Cifras de una pasada: fotogramas por segundo, minutos lentos, temperatura, batería, latencia y memoria."""
    tramos = [m for m in informe["muestras"] if m.get("fps") is not None]
    fps = [m["fps"] for m in tramos]
    termicos = [m["estado_termico"] for m in informe["muestras"]]
    primero_serio = next((m["segundo"] / 60 for m in informe["muestras"]
                          if ORDEN_TERMICO.index(m["estado_termico"]) >= 2), None)
    p95 = [m["total_p95_ms"] for m in tramos if m.get("total_p95_ms") is not None]
    primera, ultima = informe["muestras"][0], informe["muestras"][-1]
    horas = (ultima["segundo"] - primera["segundo"]) / 3600
    enchufado = any(m.get("enchufado") for m in informe["muestras"])
    return {
        "inicio": informe["inicio"], "minutos": len(tramos),
        "fps_medio": statistics.fmean(fps) if fps else None, "fps_min": min(fps, default=None),
        "fps_max": max(fps, default=None), "minutos_bajo_15": sum(f < 15 for f in fps),
        "termico_inicial": termicos[0], "termico_peor": max(termicos, key=ORDEN_TERMICO.index),
        "minuto_serious": primero_serio, "peor_p95_ms": max(p95, default=None),
        "bateria_por_hora": None if enchufado or not horas else 100 * (primera["bateria"] - ultima["bateria"]) / horas,
        "memoria_max_mb": max(m["memoria_mb"] for m in informe["muestras"]),
    }


# ---------------------------------------------------------------- escenarios (V05)

def si(texto):
    return texto.strip().lower() in ("si", "sí", "s", "x", "1", "true")


def leer_intentos(ruta):
    """Hoja apuntada a mano: una fila por intento. Las filas sin resultado se ignoran."""
    intentos = []
    with open(ruta, encoding="utf-8-sig", newline="") as f:
        for n, fila in enumerate(csv.DictReader(f, delimiter=";"), start=2):
            if not (fila.get("encontrado") or "").strip():
                continue
            try:
                segundos = fila["segundos"].strip().replace(",", ".")
                intentos.append({"escenario": int(fila["escenario_id"]), "objeto": fila["objeto"].strip(),
                                 "ubicacion": fila["ubicacion"].strip(), "vendados": si(fila["ojos_vendados"]),
                                 "encontrado": si(fila["encontrado"]),
                                 "segundos": float(segundos) if segundos else None,
                                 "rechazos": int(fila["rechazos"] or 0)})
            except (KeyError, ValueError) as error:
                raise SystemExit(f"{ruta}, línea {n}: {error}")
    return intentos


def intentos_de_metricas(rutas, desde=None):
    """Búsquedas con escenario de las exportaciones de la app, sin repetir id, como intentos.

    La exportación no dice si se hizo con los ojos vendados ni cuántos «no es esto» hubo: eso solo
    consta en la hoja apuntada a mano.
    """
    sesiones = {}
    for ruta in rutas:
        for s in json.loads(Path(ruta).read_text(encoding="utf-8"))["sesiones"]:
            sesiones[s["id"]] = s
    intentos = []
    for s in sesiones.values():
        inicio = datetime.fromisoformat(s["inicio"].replace("Z", "+00:00"))
        if s.get("escenario_id") is None or (desde and inicio.date() < desde):
            continue
        hitos = {e["datos"]["hito"]: e["t_ms"] for e in reversed(s["eventos"]) if e["tipo"] == "deteccion"}
        tamano = [e["datos"] for e in s["eventos"]
                  if e["tipo"] == "verificacion" and e["datos"].get("metodo") == "tamano"]
        intentos.append({"escenario": s["escenario_id"], "objeto": s.get("objeto_en") or "(descrito)",
                         "ubicacion": "", "vendados": None, "encontrado": s["resultado"] == "encontrado",
                         "resultado": s["resultado"], "segundos": s["duracion_ms"] / 1000, "rechazos": None,
                         "localizado_s": hitos["localizado"] / 1000 if "localizado" in hitos else None,
                         "fps": s.get("fps_medio"), "rachas_de_tamano": len(tamano),
                         "candidatos_descartados": sum(d.get("candidatos", 0) for d in tamano)})
    return intentos


def resumen_de_escenario(intentos):
    n, k = len(intentos), sum(i["encontrado"] for i in intentos)
    inf, sup = wilson(k, n)
    tiempos = [i["segundos"] for i in intentos if i["encontrado"] and i["segundos"] is not None]
    mediana, t_inf, t_sup = mediana_bootstrap(tiempos)
    rechazos = [i["rechazos"] for i in intentos if i.get("rechazos") is not None]
    return {"n": n, "exitos": k, "tasa": k / n if n else None, "inferior": inf, "superior": sup,
            "tiempos": tiempos, "mediana_s": mediana, "mediana_inf": t_inf, "mediana_sup": t_sup,
            "rechazos_medios": statistics.fmean(rechazos) if rechazos else None}


def comparar(a, b):
    """Contrastes entre dos condiciones ya resumidas: éxito (Fisher) y tiempo hasta encontrar (permutaciones)."""
    return {"p_exito": fisher_exacto(a["exitos"], a["n"] - a["exitos"], b["exitos"], b["n"] - b["exitos"]),
            "p_tiempo": permutacion_de_medianas(a["tiempos"], b["tiempos"])}


def analizar_escenarios(intentos):
    grupos = {e: resumen_de_escenario([i for i in intentos if i["escenario"] == e])
              for e in sorted({i["escenario"] for i in intentos})}
    contrastes = {(a, b): comparar(grupos[a], grupos[b]) for a, b in COMPARACIONES if a in grupos and b in grupos}
    vendados = sum(1 for i in intentos if i["vendados"])
    return grupos, contrastes, vendados


# ---------------------------------------------------------------- figuras

def figuras(salida, datos, pasadas, grupos):
    try:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
        import matplotlib.ticker
    except ImportError:
        return []
    plt.rcParams.update({"font.size": 9, "axes.spines.top": False, "axes.spines.right": False,
                         "savefig.dpi": 200, "savefig.bbox": "tight"})
    azul, naranja, gris = "#2a6f97", "#c8553d", "#6c757d"
    coma = matplotlib.ticker.FuncFormatter(lambda v, _: f"{v:g}".replace(".", ","))
    hechas = []

    objetos, _ = distribucion_coco(datos)
    fig, ax = plt.subplots(figsize=(7, 3.2))
    colores = [naranja if o["alarmas"] > 0.02 else azul for o in objetos]
    ax.bar(range(len(objetos)), [o["exhaustividad"] for o in objetos], color=colores, width=0.85)
    ax.axhline(datos["coco_lvis"]["resumen"]["calibrado"]["exhaustividad"], color=gris, ls="--", lw=0.8)
    ax.set_xlabel(f"Objetos del diccionario ordenados por exhaustividad (n = {len(objetos)})")
    ax.set_ylabel("Exhaustividad")
    ax.set_xticks([])
    ax.set_xlim(-1, len(objetos))
    ax.set_ylim(0, 1)
    ax.yaxis.set_major_formatter(coma)
    ax.legend(handles=[plt.Rectangle((0, 0), 1, 1, color=azul), plt.Rectangle((0, 0), 1, 1, color=naranja),
                       plt.Line2D([0], [0], color=gris, ls="--", lw=0.8)],
              labels=["Alarmas falsas ≤ 2 %", "Alarmas falsas > 2 %", "Media"], frameon=False, loc="upper left")
    fig.savefig(salida / "deteccion_coco_lvis.png")
    hechas.append("deteccion_coco_lvis.png")

    filas = [f for f in deteccion_orbit(datos) if f["videos"] >= MINIMO_DE_VIDEOS][::-1]
    fig, ax = plt.subplots(figsize=(7, 3.4))
    y = range(len(filas))
    ax.barh(y, [f["proporcion"] for f in filas], color=azul, height=0.7,
            xerr=[[f["proporcion"] - f["inferior"] for f in filas], [f["superior"] - f["proporcion"] for f in filas]],
            error_kw={"ecolor": "#222222", "lw": 0.8, "capsize": 2})
    ax.set_yticks(y, [f"{f['nombre']} ({f['videos']})" for f in filas])
    ax.axvline(datos["orbit"]["total"]["videos_localizados"], color=gris, ls="--", lw=0.8)
    ax.set_xlim(0, 1)
    ax.xaxis.set_major_formatter(coma)
    ax.set_xlabel("Proporción de vídeos en los que se localiza el objeto (intervalo de Wilson del 95 %)")
    fig.savefig(salida / "deteccion_orbit.png")
    hechas.append("deteccion_orbit.png")

    pares, _ = brecha_de_dominio(datos)
    pares = [p for p in pares if p["videos"] >= MINIMO_DE_VIDEOS]
    fig, ax = plt.subplots(figsize=(4.6, 4.2))
    ax.plot([0, 1], [0, 1], color=gris, ls="--", lw=0.8)
    ax.scatter([p["coco"] for p in pares], [p["orbit"] for p in pares], color=azul, s=22, zorder=3)
    for p in pares:
        # Si hay otro punto justo encima, la etiqueta se aparta de él para que no se pisen.
        encima = [q for q in pares if q is not p and abs(q["coco"] - p["coco"]) < 0.13
                  and 0 <= q["orbit"] - p["orbit"] < 0.04]
        if not encima:
            lugar, alineacion = (4, 3), "left"
        elif encima[0]["coco"] > p["coco"]:
            lugar, alineacion = (-4, 3), "right"
        else:
            lugar, alineacion = (4, -9), "left"
        ax.annotate(p["nombre"], (p["coco"], p["orbit"]), xytext=lugar, ha=alineacion,
                    textcoords="offset points", fontsize=7.5)
    ax.xaxis.set_major_formatter(coma)
    ax.yaxis.set_major_formatter(coma)
    ax.set_xlim(0, 1)
    ax.set_ylim(0, 1)
    ax.set_aspect("equal")
    ax.set_xlabel("Exhaustividad en COCO/LVIS (por imagen)")
    ax.set_ylabel("Exhaustividad en ORBIT (por fotograma)")
    fig.savefig(salida / "brecha_de_dominio.png")
    hechas.append("brecha_de_dominio.png")

    if grupos:
        claves = list(grupos)
        fig, (a1, a2) = plt.subplots(1, 2, figsize=(7.4, 3.2))
        tasas = [grupos[c]["tasa"] for c in claves]
        a1.bar(range(len(claves)), tasas, color=azul,
               yerr=[[t - grupos[c]["inferior"] for t, c in zip(tasas, claves)],
                     [grupos[c]["superior"] - t for t, c in zip(tasas, claves)]],
               error_kw={"lw": 0.8, "capsize": 3})
        a1.set_ylim(0, 1)
        a1.yaxis.set_major_formatter(coma)
        a1.set_ylabel("Tasa de éxito (Wilson 95 %)")
        a2.boxplot([grupos[c]["tiempos"] or [float("nan")] for c in claves], positions=range(len(claves)),
                   medianprops={"color": naranja})
        a2.set_ylabel("Tiempo hasta encontrar (s)")
        for eje in (a1, a2):
            eje.set_xticks(range(len(claves)), [f"E{c}\n(n = {grupos[c]['n']})" for c in claves])
        fig.savefig(salida / "escenarios.png")
        hechas.append("escenarios.png")
    plt.close("all")
    return hechas


# ---------------------------------------------------------------- informe

def hojas_de_v03(carpeta):
    """Filas con medida de cada hoja de V03 (la columna de la medida de la app no está vacía)."""
    medida = {"distancia.csv": "distancia_app_m", "ancla.csv": "segundos", "obstaculos.csv": "resultado_app"}
    cuenta = {}
    for nombre, columna in medida.items():
        ruta = carpeta / nombre
        if ruta.exists():
            with open(ruta, encoding="utf-8-sig", newline="") as f:
                filas = list(csv.DictReader(f, delimiter=";"))
            cuenta[nombre] = (sum(1 for x in filas if (x.get(columna) or "").strip()), len(filas))
    return cuenta


def informe(datos, pasadas, v03, intentos, origen_intentos):
    p = ["# Análisis de los resultados de la evaluación (V04)", "",
         "Generado por `analizar_v04.py`; no editar a mano. Intervalos del 95 %: Wilson para proporciones y "
         "bootstrap (10 000 remuestreos) para medianas.", ""]

    t, r = datos["orbit"]["total"], datos["coco_lvis"]["resumen"]
    objetos, q = distribucion_coco(datos)
    p += ["## Detección (V02)", "",
          f"COCO/LVIS, {len(objetos)} objetos, umbral calibrado: exhaustividad media {es(r['calibrado']['exhaustividad'], 2)}; "
          f"cuartiles {es(q[0], 2)}, {es(q[1], 2)} y {es(q[2], 2)}; {sum(o['exhaustividad'] < 0.25 for o in objetos)} objetos "
          f"por debajo de 0,25 y {sum(o['exhaustividad'] >= 0.75 for o in objetos)} con 0,75 o más. "
          f"{r['calibrado']['objetos_con_alarmas_sobre_2']} objetos superan el 2 % de alarmas falsas con el que se calibraron "
          f"({r['localizacion']['objetos_con_alarmas_sobre_2']} con el umbral de localización).", ""]
    k = round(t["videos_localizados"] * t["videos"])
    inf, sup = wilson(k, t["videos"])
    p += [f"ORBIT: objeto localizado en {k} de {t['videos']} vídeos, {pct(k / t['videos'])} (IC 95 %: {pct(inf)} a {pct(sup)}). "
          "El intervalo trata los vídeos como independientes y hay varios por persona, así que es algo optimista.", "",
          tabla(["Objeto", "Vídeos", "Localizados", "Proporción", "IC 95 %", "Primera localización errónea"],
                [[f["nombre"], f["videos"], f["localizados"], pct(f["proporcion"]),
                  f"{pct(f['inferior'])} a {pct(f['superior'])}", f["erroneas"]] for f in deteccion_orbit(datos)],
                derecha=(1, 2, 3, 4, 5)), ""]
    pares, rho = brecha_de_dominio(datos)
    medias = statistics.fmean(x["coco"] for x in pares), statistics.fmean(x["orbit"] for x in pares)
    p += [f"Brecha entre conjuntos, {len(pares)} objetos presentes en los dos: exhaustividad media {es(medias[0], 2)} en "
          f"COCO/LVIS y {es(medias[1], 2)} en ORBIT; correlación de rangos de Spearman {es(rho, 2)}; "
          f"{sum(x['orbit'] < x['coco'] for x in pares)} de {len(pares)} objetos empeoran en ORBIT.", "",
          tabla(["Objeto", "Vídeos de ORBIT", "COCO/LVIS", "ORBIT", "Diferencia"],
                [[x["nombre"], x["videos"], es(x["coco"], 2), es(x["orbit"], 2), es(x["orbit"] - x["coco"], 2).replace("-", "−")]
                 for x in pares], derecha=(1, 2, 3, 4)), ""]

    p += ["## Rendimiento en el iPhone (V01)", ""]
    if pasadas:
        p += [tabla(["Inicio (UTC)", "Min", "fot/s medio", "fot/s mín.–máx.", "Min < 15 fot/s", "Térmico inicial",
                     "Peor térmico", "Min hasta serious", "Peor p95 total (ms)", "Batería (puntos/h)", "Memoria máx. (MB)"],
                    [[x["inicio"][:16].replace("T", " "), x["minutos"], es(x["fps_medio"]),
                      f"{es(x['fps_min'])}–{es(x['fps_max'])}", x["minutos_bajo_15"], x["termico_inicial"],
                      x["termico_peor"], es(x["minuto_serious"], 0), es(x["peor_p95_ms"]),
                      es(x["bateria_por_hora"]) if x["bateria_por_hora"] is not None else "enchufado",
                      es(x["memoria_max_mb"], 0)] for x in pasadas], derecha=range(1, 11)), "",
              "Son tres pasadas únicas en condiciones distintas (carga, temperatura de partida, comprobación automática): "
              "describen lo ocurrido, no permiten un contraste estadístico entre ellas.", ""]
    else:
        p += ["Sin informes de resistencia.", ""]

    p += ["## Distancia y obstáculos (V03)", ""]
    if any(n for n, _ in v03.values()):
        p += ["Hay medidas: las tablas las calcula `evaluacion/v03/analizar_v03.py`.", ""]
    else:
        p += ["**Sin medidas.** " + "; ".join(f"`{h}`: {n} de {total} filas rellenas" for h, (n, total) in v03.items())
              + ". RF-03 (distancia, dirección y ancla) y RF-06 (aviso de obstáculos) quedan sin verificar.", ""]

    p += ["## Escenarios de búsqueda (V05)", ""]
    if not intentos:
        p += ["**Sin datos.** No hay búsquedas con escenario en las exportaciones ni hoja de intentos. La comparación "
              f"entre condiciones y el objetivo de {BUSQUEDAS_DE_OE9} búsquedas con los ojos vendados quedan sin verificar.", ""]
        return "\n".join(p), {}
    grupos, contrastes, vendados = analizar_escenarios(intentos)
    p += [f"Fuente: {origen_intentos}. {len(intentos)} intentos; {vendados} con los ojos vendados "
          f"(objetivo: {BUSQUEDAS_DE_OE9}).", "",
          tabla(["Escenario", "Intentos", "Encontrados", "Tasa de éxito", "IC 95 %", "Mediana hasta encontrar (s)",
                 "IC 95 %", "«No es esto» por intento"],
                [[f"{e} · {ESCENARIOS.get(e, 'sin nombre')}", g["n"], g["exitos"], pct(g["tasa"]),
                  f"{pct(g['inferior'])} a {pct(g['superior'])}", es(g["mediana_s"]),
                  f"{es(g['mediana_inf'])} a {es(g['mediana_sup'])}", es(g["rechazos_medios"], 2)]
                 for e, g in grupos.items()], derecha=range(1, 8)), ""]
    for (a, b), c in contrastes.items():
        p += [f"Escenario {a} frente a {b}: éxito, Fisher exacto p = {es(c['p_exito'], 3)}; tiempo hasta encontrar, "
              f"permutación de medianas p = {es(c['p_tiempo'], 3)}."]
    p += ["", "Un único participante, que además conoce la casa y la aplicación: los contrastes describen estas sesiones "
          "y no se pueden generalizar a otros usuarios.", ""]
    descartes = [i for i in intentos if i.get("rachas_de_tamano") is not None]
    if descartes:
        con = sum(1 for i in descartes if i["rachas_de_tamano"])
        p += [f"Filtro de tamaño con LiDAR (RF-16): actuó en {con} de {len(descartes)} búsquedas; "
              f"{sum(i['candidatos_descartados'] for i in descartes)} candidatos descartados en total.", ""]
    return "\n".join(p), grupos


def principal():
    a = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    a.add_argument("--metricas", nargs="*", default=[])
    a.add_argument("--intentos")
    a.add_argument("--desde", default="2026-11-24", help="descarta las búsquedas anteriores (contaban el segundo plano)")
    a.add_argument("--salida", default=str(RAIZ / "evaluacion/v04/resultados"))
    args = a.parse_args()

    datos = json.loads((RAIZ / "evaluacion/v02/resultados/deteccion.json").read_text(encoding="utf-8"))
    informes = [json.loads(r.read_text(encoding="utf-8")) for r in sorted((RAIZ / "evaluacion/v01/datos").glob("*.json"))]
    pasadas = sorted((resumen_de_resistencia(i) for i in informes if "muestras" in i), key=lambda x: x["inicio"])
    v03 = hojas_de_v03(RAIZ / "evaluacion/v03/datos")
    if args.intentos:
        intentos, origen = leer_intentos(args.intentos), "hoja apuntada a mano"
    else:
        intentos = intentos_de_metricas(args.metricas, datetime.fromisoformat(args.desde).date())
        origen = "métricas exportadas de la app"

    salida = Path(args.salida)
    salida.mkdir(parents=True, exist_ok=True)
    texto, grupos = informe(datos, pasadas, v03, intentos, origen)
    (salida / "resultados.md").write_text(texto.rstrip() + "\n", encoding="utf-8")
    print(f"{salida / 'resultados.md'} · figuras: {', '.join(figuras(salida, datos, pasadas, grupos)) or 'ninguna'}")


if __name__ == "__main__":
    principal()
