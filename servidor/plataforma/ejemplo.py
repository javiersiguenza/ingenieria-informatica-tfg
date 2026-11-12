# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Datos de ejemplo para ver los paneles antes de que la app envíe métricas reales (S04).

SON DATOS INVENTADOS: sirven para comprobar que los paneles funcionan, no para la evaluación ni
para la memoria. Se reconocen porque el modelo del dispositivo es «simulado» y los escenarios
empiezan por «Ejemplo: »; en los paneles se excluyen con la variable «Modelo».

Las búsquedas pasan por los mismos esquemas que la API (plataforma.metricas.Lote), así que
tienen exactamente la forma de lo que enviará la app.

Uso, con BD_URL en el entorno:
    python -m plataforma.ejemplo cargar     # sustituye los datos de ejemplo anteriores
    python -m plataforma.ejemplo borrar
"""

import argparse
import random
import sys
import uuid
from datetime import UTC, datetime, timedelta

from sqlalchemy import Engine, create_engine, delete, insert, select
from sqlalchemy.orm import Session

from plataforma.configuracion import url_bd
from plataforma.metricas import MAX_SESIONES_POR_LOTE, Lote
from plataforma.modelos import Dispositivo, Escenario, Evento, SesionBusqueda

MODELO = "simulado"
PREFIJO = "Ejemplo: "
VERSIONES = ("0.1 (ejemplo)", "0.2 (ejemplo)")
# escenario → (objeto del diccionario, probabilidad de encontrarlo, segundos típicos)
ESCENARIOS = {
    "gafas sobre la mesa": ("glasses", 0.9, 14),
    "mando en el sofá": ("remote control", 0.8, 22),
    "llaves en la estantería": ("keys", 0.55, 35),
    "taza en la encimera": ("mug", 0.85, 18),
}
# etapa → milisegundos típicos (arquitectura.md, figura A7); «total» = del fotograma a la señal.
ETAPAS = {"preparacion": 4, "detector": 18, "filtros": 0.6, "fusion": 1.5, "arbitro": 0.5}


def _latencia(azar: random.Random, etapa: str, tipico: float, fotogramas: int, t_ms: int) -> dict:
    p50 = tipico * azar.uniform(0.85, 1.2)
    p95 = p50 * azar.uniform(1.3, 1.9)
    datos = {
        "etapa": etapa,
        "n": fotogramas,
        "media_ms": round(p50 * 1.08, 2),
        "p50_ms": round(p50, 2),
        "p95_ms": round(p95, 2),
        "max_ms": round(p95 * azar.uniform(1.2, 3.0), 2),
    }
    return {"tipo": "latencia", "t_ms": t_ms, "datos": datos}


def _busqueda(azar: random.Random, escenario_id: int, nombre: str, inicio: datetime) -> dict:
    objeto, exito, segundos = ESCENARIOS[nombre]
    encontrado = azar.random() < exito
    resultado = "encontrado" if encontrado else azar.choice(["cancelado", "tiempo"])
    duracion = min(60_000, int(azar.lognormvariate(0, 0.45) * segundos * 1000))
    if resultado == "tiempo":
        duracion = 60_000
    fps = azar.uniform(24, 30)
    eventos = []
    if encontrado or azar.random() < 0.5:
        t = int(duracion * azar.uniform(0.1, 0.5))
        distancia = azar.uniform(1.0, 3.5)
        eventos.append(_deteccion("localizado", t, azar.uniform(0.3, 0.9), distancia))
        if azar.random() < 0.3:
            t_perdido = t + int((duracion - t) * 0.3)
            eventos.append(_deteccion("perdido", t_perdido, None, None))
            if encontrado:
                eventos.append(
                    _deteccion("recuperado", t_perdido + 900, azar.uniform(0.3, 0.9), distancia / 2)
                )
        if encontrado:
            eventos.append(_deteccion("alcance", duracion - 400, azar.uniform(0.5, 0.95), 0.25))
    for _ in range(azar.choice([0, 0, 1, 1, 2, 3])):
        nivel = azar.choice(["precaucion", "precaucion", "peligro", "desconocido"])
        datos = {"nivel": nivel, "clase": azar.choice(["mesa", "pared", "asiento", "ninguna"])}
        if nivel != "desconocido":
            datos["distancia_m"] = round(azar.uniform(0.2, 0.5 if nivel == "peligro" else 1.0), 2)
        eventos.append({"tipo": "aviso", "t_ms": azar.randrange(duracion + 1), "datos": datos})
    if azar.random() < 0.4:
        veredicto = azar.choice(["aceptado", "rechazado", "rechazado"])
        datos = {"metodo": "tamano", "veredicto": veredicto}
        t = azar.randrange(duracion + 1)
        eventos.append({"tipo": "verificacion", "t_ms": t, "datos": datos})
    fotogramas = max(1, int(duracion / 1000 * fps))
    for etapa, tipico in ETAPAS.items():
        eventos.append(_latencia(azar, etapa, tipico, fotogramas, duracion))
    # Una de cada veinte búsquedas va mal de tiempo, para ver el umbral de 200 ms en el panel.
    total = sum(ETAPAS.values()) + 10
    eventos.append(
        _latencia(azar, "total", total * (6 if azar.random() < 0.05 else 1), fotogramas, duracion)
    )
    eventos.sort(key=lambda e: e["t_ms"])
    del_diccionario = azar.random() < 0.85
    return {
        "id": str(uuid.UUID(int=azar.getrandbits(128), version=4)),
        "inicio": inicio.isoformat(),
        "escenario_id": escenario_id,
        "objeto_en": objeto if del_diccionario else None,
        "origen_vector": "diccionario" if del_diccionario else "codificador",
        "resultado": resultado,
        "duracion_ms": duracion,
        "fps_medio": round(fps, 1),
        "eventos": eventos,
    }


def _deteccion(hito: str, t_ms: int, confianza: float | None, distancia: float | None) -> dict:
    datos: dict = {"hito": hito}
    if confianza is not None:
        datos["confianza"] = round(confianza, 2)
    if distancia is not None:
        datos["distancia_m"] = round(distancia, 2)
    return {"tipo": "deteccion", "t_ms": max(0, t_ms), "datos": datos}


def borrar(motor: Engine) -> int:
    """Borra los dispositivos simulados (y en cascada sus búsquedas) y los escenarios de ejemplo."""
    with Session(motor) as bd:
        borrados = bd.execute(delete(Dispositivo).where(Dispositivo.modelo == MODELO)).rowcount
        bd.execute(delete(Escenario).where(Escenario.nombre.startswith(PREFIJO, autoescape=True)))
        bd.commit()
        return borrados


def cargar(
    motor: Engine,
    *,
    busquedas: int = 120,
    dias: int = 14,
    semilla: int = 1,
    ahora: datetime | None = None,
) -> int:
    """Sustituye los datos de ejemplo por «busquedas» búsquedas repartidas en los últimos «dias»."""
    borrar(motor)
    azar = random.Random(semilla)
    ahora = ahora or datetime.now(UTC)
    with Session(motor) as bd:
        escenarios = {}
        for nombre in ESCENARIOS:
            escenario = Escenario(nombre=PREFIJO + nombre)
            bd.add(escenario)
            bd.flush()
            escenarios[nombre] = escenario.id
        dispositivos = []
        for version in VERSIONES:
            # Sin token utilizable: nadie puede enviar ni borrar con estas instalaciones.
            dispositivo = Dispositivo(
                hash_token=f"{azar.getrandbits(256):064x}", modelo=MODELO, version_app=version
            )
            bd.add(dispositivo)
            bd.flush()
            dispositivos.append(dispositivo.id)

        sesiones = []
        for _ in range(busquedas):
            nombre = azar.choice(list(ESCENARIOS))
            inicio = ahora - timedelta(minutes=5 + azar.random() * dias * 24 * 60)
            sesiones.append(_busqueda(azar, escenarios[nombre], nombre, inicio))
        for i in range(0, len(sesiones), MAX_SESIONES_POR_LOTE):
            # Misma validación que POST /v1/metricas/lotes.
            lote = Lote.model_validate({"sesiones": sesiones[i : i + MAX_SESIONES_POR_LOTE]})
            for s in lote.sesiones:
                bd.execute(
                    insert(SesionBusqueda).values(
                        dispositivo_id=azar.choice(dispositivos),
                        **s.model_dump(exclude={"eventos"}),
                    )
                )
                bd.execute(
                    insert(Evento),
                    [{"sesion_id": s.id, **e.model_dump()} for e in s.eventos],
                )
        bd.commit()
        return len(sesiones)


def hay_datos_de_ejemplo(motor: Engine) -> bool:
    with Session(motor) as bd:
        return bd.scalar(select(Dispositivo.id).where(Dispositivo.modelo == MODELO)) is not None


def main(argumentos: list[str] | None = None) -> int:
    analizador = argparse.ArgumentParser(description="Datos de ejemplo (inventados) de los paneles")
    analizador.add_argument("orden", choices=["cargar", "borrar"])
    opciones = analizador.parse_args(argumentos)
    motor = create_engine(url_bd())
    if opciones.orden == "cargar":
        print(f"{cargar(motor)} búsquedas de ejemplo cargadas (modelo «{MODELO}»)")
    else:
        print(f"{borrar(motor)} dispositivos de ejemplo borrados, con sus búsquedas")
    return 0


if __name__ == "__main__":
    sys.exit(main())
