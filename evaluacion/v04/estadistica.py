# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Estadística del análisis de resultados (V04), solo con la biblioteca estándar.

Las muestras de la evaluación son pequeñas (decenas de búsquedas, una decena de objetos), así que se
usan intervalos y contrastes que no suponen normalidad: Wilson para proporciones, bootstrap para
medianas, Fisher exacto para comparar proporciones, permutaciones para comparar medianas y Spearman
para la relación entre dos medidas.
"""
import math
import random
import statistics

Z95 = 1.959963984540054


def wilson(exitos, n, z=Z95):
    """Intervalo de Wilson de una proporción: (inferior, superior). Sin datos, (0, 1)."""
    if n == 0:
        return 0.0, 1.0
    p = exitos / n
    den = 1 + z * z / n
    centro = (p + z * z / (2 * n)) / den
    radio = z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / den
    return max(0.0, centro - radio), min(1.0, centro + radio)


def mediana_bootstrap(valores, repeticiones=10000, semilla=2026):
    """(mediana, inferior, superior) con intervalo percentil del 95 %. Con menos de 3 valores no hay intervalo."""
    if not valores:
        return None, None, None
    m = statistics.median(valores)
    if len(valores) < 3:
        return m, None, None
    azar = random.Random(semilla)
    n = len(valores)
    medianas = sorted(statistics.median(azar.choices(valores, k=n)) for _ in range(repeticiones))
    return m, medianas[int(0.025 * repeticiones)], medianas[int(0.975 * repeticiones) - 1]


def fisher_exacto(a, b, c, d):
    """p bilateral de la tabla [[a, b], [c, d]] (suma de las tablas tan improbables o más que la observada)."""
    f1, f2, c1, n = a + b, c + d, a + c, a + b + c + d
    if n == 0:
        return 1.0

    def prob(x):
        return math.comb(f1, x) * math.comb(f2, c1 - x) / math.comb(n, c1)

    observada = prob(a)
    p = sum(prob(x) for x in range(max(0, c1 - f2), min(f1, c1) + 1) if prob(x) <= observada * (1 + 1e-9))
    return min(1.0, p)


def permutacion_de_medianas(x, y, repeticiones=10000, semilla=2026):
    """p bilateral de la diferencia de medianas entre dos grupos, barajando las etiquetas."""
    if len(x) < 2 or len(y) < 2:
        return None
    observada = abs(statistics.median(x) - statistics.median(y))
    todos, nx = list(x) + list(y), len(x)
    azar = random.Random(semilla)
    iguales = 0
    for _ in range(repeticiones):
        azar.shuffle(todos)
        if abs(statistics.median(todos[:nx]) - statistics.median(todos[nx:])) >= observada - 1e-12:
            iguales += 1
    return (iguales + 1) / (repeticiones + 1)


def _rangos(valores):
    orden = sorted(range(len(valores)), key=lambda i: valores[i])
    rangos = [0.0] * len(valores)
    i = 0
    while i < len(orden):
        j = i
        while j + 1 < len(orden) and valores[orden[j + 1]] == valores[orden[i]]:
            j += 1
        for k in range(i, j + 1):
            rangos[orden[k]] = (i + j) / 2 + 1
        i = j + 1
    return rangos


def spearman(x, y):
    """Coeficiente de correlación de rangos (con empates). None con menos de 3 pares o sin variación."""
    if len(x) != len(y) or len(x) < 3:
        return None
    rx, ry = _rangos(x), _rangos(y)
    mx, my = statistics.fmean(rx), statistics.fmean(ry)
    num = sum((a - mx) * (b - my) for a, b in zip(rx, ry))
    den = math.sqrt(sum((a - mx) ** 2 for a in rx) * sum((b - my) ** 2 for b in ry))
    return num / den if den else None
