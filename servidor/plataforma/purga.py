# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Purga de las métricas al cerrar la evaluación (S09, RNF-10, apartado 4.1.5 de la memoria).

Borra todas las instalaciones con sus búsquedas y eventos, también las de quien perdió el token y
ya no puede suprimirlas desde la app (S08). No toca las cuentas, sus datos ni los escenarios.
Antes se pueden extraer resultados agregados por escenario, que sí se conservan.

En el servidor se usa despliegue/purgar_metricas.sh, que además cierra la recepción y sustituye
las copias de seguridad. Uso directo, con BD_URL (la del propietario) en el entorno:
    python -m plataforma.purga contar
    python -m plataforma.purga agregar > resultados.csv
    python -m plataforma.purga purgar --confirmar     # no se puede deshacer
"""

import argparse
import csv
import sys
from typing import TextIO

from sqlalchemy import Engine, create_engine, text

from plataforma.configuracion import url_bd

TABLAS = ("dispositivo", "sesion_busqueda", "evento")

# Solo por escenario y, en las latencias, por etapa: ni identificadores, ni fechas, ni modelo, ni
# objeto buscado. Se excluyen los datos inventados de plataforma.ejemplo.
_BUSQUEDAS = """
SELECT 'busquedas' AS medida, escenario, resultado AS detalle, count(*) AS n,
       avg(duracion_ms)::float8 AS media,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY duracion_ms) AS mediana,
       max(duracion_ms) AS maximo
FROM panel.busquedas WHERE modelo <> 'simulado' GROUP BY escenario, resultado
"""
_LATENCIAS = """
SELECT 'latencia_p95_ms', escenario, etapa, count(*), avg(p95_ms),
       percentile_cont(0.5) WITHIN GROUP (ORDER BY p95_ms), max(p95_ms)
FROM panel.latencias WHERE modelo <> 'simulado' AND p95_ms IS NOT NULL GROUP BY escenario, etapa
"""
COLUMNAS = ("medida", "escenario", "detalle", "n", "media", "mediana", "maximo")


def contar(motor: Engine) -> dict[str, int]:
    with motor.connect() as bd:
        return {t: bd.execute(text(f"SELECT count(*) FROM {t}")).scalar_one() for t in TABLAS}


def agregar(motor: Engine, salida: TextIO) -> None:
    """Escribe en CSV los resultados agregados (duraciones de las búsquedas en milisegundos)."""
    escritor = csv.writer(salida)
    escritor.writerow(COLUMNAS)
    with motor.connect() as bd:
        for fila in bd.execute(text(f"{_BUSQUEDAS} UNION ALL {_LATENCIAS} ORDER BY 1, 2, 3")):
            escritor.writerow(round(v, 2) if isinstance(v, float) else v for v in fila)


def purgar(motor: Engine) -> dict[str, int]:
    """Borra todas las métricas y devuelve cuántas filas había en cada tabla.

    TRUNCATE y no DELETE: los ficheros de las tablas se sustituyen al confirmar, mientras que con
    DELETE las filas seguirían en el disco hasta el siguiente VACUUM. Sin CASCADE: si algún día
    otra tabla depende de estas, falla en vez de vaciarla también.
    """
    with motor.begin() as bd:
        bd.execute(text(f"LOCK TABLE {', '.join(TABLAS)} IN ACCESS EXCLUSIVE MODE"))
        antes = {t: bd.execute(text(f"SELECT count(*) FROM {t}")).scalar_one() for t in TABLAS}
        bd.execute(text(f"TRUNCATE {', '.join(TABLAS)}"))
    return antes


def main(argumentos: list[str] | None = None) -> int:
    analizador = argparse.ArgumentParser(description="Purga de las métricas")
    ordenes = analizador.add_subparsers(dest="orden", required=True)
    ordenes.add_parser("contar")
    ordenes.add_parser("agregar")
    ordenes.add_parser("purgar").add_argument("--confirmar", action="store_true")
    opciones = analizador.parse_args(argumentos)
    if opciones.orden == "purgar" and not opciones.confirmar:
        print("No se ha borrado nada: falta --confirmar.", file=sys.stderr)
        return 1
    motor = create_engine(url_bd())
    if opciones.orden == "agregar":
        agregar(motor, sys.stdout)
        return 0
    filas = purgar(motor) if opciones.orden == "purgar" else contar(motor)
    for tabla, n in filas.items():
        print(f"{tabla}\t{n}{' (borradas)' if opciones.orden == 'purgar' else ''}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
