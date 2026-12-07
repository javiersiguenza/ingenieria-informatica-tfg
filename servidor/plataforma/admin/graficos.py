# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Gráficos en SVG generados en el servidor: sin bibliotecas de JavaScript de terceros, así la
política de seguridad de contenidos puede prohibir todo script que no sea del propio panel.
Sin atributos «style» (la CSP también los prohíbe): los colores van por clases. Cada gráfico
lleva un título y una descripción para los lectores de pantalla."""

from markupsafe import Markup, escape


def _svg(ancho: int, alto: int, titulo: str, contenido: str, clase: str = "") -> Markup:
    return Markup(
        f'<svg class="grafico {clase}" viewBox="0 0 {ancho} {alto}" role="img" '
        f'aria-label="{escape(titulo)}" preserveAspectRatio="none">'
        f"<title>{escape(titulo)}</title>{contenido}</svg>"
    )


def sparkline(valores: list[float], titulo: str, ancho: int = 160, alto: int = 40) -> Markup:
    if not valores:
        return Markup("")
    maximo = max(max(valores), 1)
    paso = ancho / max(len(valores) - 1, 1)
    puntos = [(i * paso, alto - 3 - (v / maximo) * (alto - 8)) for i, v in enumerate(valores)]
    linea = " ".join(f"{x:.1f},{y:.1f}" for x, y in puntos)
    area = f"0,{alto} {linea} {ancho},{alto}"
    x, y = puntos[-1]
    return _svg(
        ancho,
        alto,
        titulo,
        f'<polygon class="area" points="{area}"/>'
        f'<polyline class="linea" points="{linea}" vector-effect="non-scaling-stroke"/>'
        f'<circle class="punto" cx="{x:.1f}" cy="{y:.1f}" r="3"/>',
        "chispa",
    )


def barras_por_dia(filas: list, titulo: str) -> Markup:
    """Búsquedas por día (alto total) con la parte encontrada resaltada."""
    if not filas:
        return Markup("")
    ancho, alto, base = 700, 180, 150
    maximo = max(max(f["total"] for f in filas), 1)
    hueco = ancho / len(filas)
    barra = hueco * 0.62
    partes = []
    for i, f in enumerate(filas):
        x = i * hueco + (hueco - barra) / 2
        h_total = (f["total"] / maximo) * (base - 18)
        h_ok = (f["encontradas"] / maximo) * (base - 18)
        etiqueta = f["dia"].strftime("%d/%m")
        partes.append(
            f'<g><title>{etiqueta}: {f["total"]} búsquedas, {f["encontradas"]} encontradas'
            f"</title>"
            f'<rect class="b-total" x="{x:.1f}" y="{base - h_total:.1f}" width="{barra:.1f}" '
            f'height="{max(h_total, 1.5):.1f}" rx="3"/>'
            f'<rect class="b-ok" x="{x:.1f}" y="{base - h_ok:.1f}" width="{barra:.1f}" '
            f'height="{h_ok:.1f}" rx="3"/>'
        )
        if f["total"]:
            partes.append(
                f'<text class="b-valor" x="{x + barra / 2:.1f}" y="{base - h_total - 5:.1f}">'
                f'{f["total"]}</text>'
            )
        if i % 2 == len(filas) % 2 or len(filas) <= 10:
            partes.append(
                f'<text class="b-eje" x="{x + barra / 2:.1f}" y="{alto - 8}">{etiqueta}</text>'
            )
        partes.append("</g>")
    partes.append(f'<line class="eje" x1="0" y1="{base}" x2="{ancho}" y2="{base}"/>')
    return _svg(ancho, alto, titulo, "".join(partes), "barras")


def anillo(fraccion: float | None, titulo: str, dato: str = "", objetivo: int = 1) -> Markup:
    """Indicador circular de 0 a 1 (p. ej. progreso de la evaluación). Con `dato`, el script lo
    mueve con el canal en directo (data-anillo)."""
    f = 0.0 if fraccion is None else max(0.0, min(fraccion, 1.0))
    r, c = 42, 2 * 3.14159265 * 42
    vivo = f' data-anillo="{escape(dato)}" data-objetivo="{objetivo}"' if dato else ""
    return _svg(
        100,
        100,
        titulo,
        f'<circle class="anillo-fondo" cx="50" cy="50" r="{r}"/>'
        f'<circle class="anillo-valor" cx="50" cy="50" r="{r}"{vivo} '
        f'stroke-dasharray="{c * f:.1f} {c:.1f}" transform="rotate(-90 50 50)"/>',
        "anillo",
    )


def vivo(dato: str, titulo: str, maximo: float = 100) -> Markup:
    """Gráfica que dibuja el script con los datos del canal en directo (los últimos 3 minutos).
    Se sirve vacía, con la rejilla; las proporciones las fija el CSS (aspect-ratio)."""
    rejilla = "".join(
        f'<line class="vivo-rejilla" x1="0" y1="{y}" x2="300" y2="{y}"/>' for y in (8, 42, 76)
    )
    return Markup(
        f'<svg class="grafico vivo" viewBox="0 0 300 80" role="img" '
        f'aria-label="{escape(titulo)}" data-grafica="{escape(dato)}" data-max="{maximo}">'
        f"<title>{escape(titulo)}</title>{rejilla}"
        '<polygon class="vivo-area" points=""/>'
        '<polyline class="vivo-linea" points=""/>'
        '<circle class="vivo-halo" cx="-10" cy="-10" r="6"/>'
        '<circle class="vivo-punto" cx="-10" cy="-10" r="3"/></svg>'
    )


def linea_de_tiempo(eventos: list, duracion_ms: int, titulo: str) -> Markup:
    """Eventos de una búsqueda sobre su duración: una fila por tipo."""
    tipos = ["deteccion", "verificacion", "aviso", "latencia"]
    ancho, fila, izquierda = 760, 30, 110
    alto = fila * len(tipos) + 30
    total = max(duracion_ms, max((e["t_ms"] for e in eventos), default=0), 1)
    util = ancho - izquierda - 10
    partes = []
    for i, tipo in enumerate(tipos):
        y = 14 + i * fila
        partes.append(f'<text class="t-tipo" x="0" y="{y + 5}">{tipo}</text>')
        partes.append(f'<line class="t-carril" x1="{izquierda}" y1="{y}" x2="{ancho - 10}" '
                      f'y2="{y}"/>')
        for e in (e for e in eventos if e["tipo"] == tipo):
            x = izquierda + util * e["t_ms"] / total
            datos = ", ".join(f"{k}={v}" for k, v in (e["datos"] or {}).items())
            partes.append(
                f'<circle class="ev-{tipo}" cx="{x:.1f}" cy="{y}" r="5">'
                f"<title>{e['t_ms'] / 1000:.1f} s · {escape(datos)}</title></circle>"
            )
    for s in range(0, 6):
        x = izquierda + util * s / 5
        partes.append(f'<text class="t-eje" x="{x:.1f}" y="{alto - 4}">'
                      f"{total * s / 5 / 1000:.0f} s</text>")
    return _svg(ancho, alto, titulo, "".join(partes), "tiempo")


def barras_de_clases(clases: dict[str, int]) -> Markup:
    """Respuestas por tipo (2xx, 3xx, 4xx, 5xx) en barras horizontales."""
    total = sum(clases.values())
    if not total:
        return Markup('<p class="vacio">Sin peticiones en el intervalo.</p>')
    ancho, fila, margen = 700, 34, 60
    color = {"2xx": "b-ok", "3xx": "b-total", "4xx": "b-aviso", "5xx": "b-mal"}
    maximo = max(clases.values())
    partes = []
    for i, (clase, n) in enumerate(clases.items()):
        y = i * fila + 6
        largo = (n / maximo) * (ancho - margen - 90)
        partes.append(
            f'<g><title>{clase}: {n}</title>'
            f'<text class="b-eje h" x="0" y="{y + 15}">{clase}</text>'
            f'<rect class="{color.get(clase, "b-total")}" x="{margen}" y="{y}" '
            f'width="{max(largo, 1.5):.1f}" height="20" rx="4"/>'
            f'<text class="b-valor h" x="{margen + largo + 8:.1f}" y="{y + 15}">{n} '
            f"({n * 100 / total:.0f} %)</text></g>"
        )
    titulo = "Respuestas de la API por tipo: " + ", ".join(f"{c} {n}" for c, n in clases.items())
    return _svg(ancho, fila * len(clases) + 8, titulo, "".join(partes), "barras clases")
