# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Escenarios de las pruebas de evaluación (V05). Los gestiona el supervisor desde el servidor;
la API solo los lista, porque no hay (ni hace falta) un usuario administrador.

Uso, con BD_URL en el entorno:
    python -m plataforma.escenarios listar
    python -m plataforma.escenarios crear "gafas sobre la mesa"
"""

import argparse
import sys

from sqlalchemy import Engine, create_engine, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from plataforma.configuracion import url_bd
from plataforma.modelos import Escenario


def listar(motor: Engine) -> list[tuple[int, str]]:
    with Session(motor) as bd:
        return [(e.id, e.nombre) for e in bd.scalars(select(Escenario).order_by(Escenario.id))]


def crear(motor: Engine, nombre: str) -> int:
    """Crea el escenario y devuelve su identificador. ValueError si el nombre no vale o existe."""
    with Session(motor) as bd:
        escenario = Escenario(nombre=nombre.strip())
        bd.add(escenario)
        try:
            bd.commit()
        except IntegrityError:
            raise ValueError("Nombre vacío, de más de 120 caracteres o ya existente") from None
        return escenario.id


def main(argumentos: list[str] | None = None) -> int:
    analizador = argparse.ArgumentParser(description="Escenarios de las pruebas de evaluación")
    ordenes = analizador.add_subparsers(dest="orden", required=True)
    ordenes.add_parser("listar")
    ordenes.add_parser("crear").add_argument("nombre")
    opciones = analizador.parse_args(argumentos)
    motor = create_engine(url_bd())
    if opciones.orden == "crear":
        try:
            print(crear(motor, opciones.nombre))
        except ValueError as error:
            print(error, file=sys.stderr)
            return 1
    else:
        for identificador, nombre in listar(motor):
            print(f"{identificador}\t{nombre}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
