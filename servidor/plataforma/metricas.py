# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Métricas seudónimas de las búsquedas (RF-10, AD-16). Rutas de arquitectura.md §8.2.

- Una instalación se registra sin cuenta y recibe un token de dispositivo aleatorio; el servidor
  solo guarda su SHA-256. Ese token es lo único que identifica los envíos.
- La app envía las búsquedas terminadas en lotes. El identificador de cada búsqueda lo genera la
  app: si un lote se reenvía porque la respuesta se perdió, lo ya guardado no se duplica.
- Lo que se acepta es una lista cerrada (RNF-12): números, códigos cortos y, solo si la consulta
  es del diccionario, el nombre del objeto. No hay ningún campo donde quepa texto libre, una
  imagen o audio. Las restricciones CHECK de la base de datos repiten estas reglas.
- Quien instala la app puede suprimir todo lo que su instalación ha enviado (RNF-10, S08) con el
  mismo token: se borra el dispositivo y, en cascada, sus búsquedas y eventos.
"""

import math
import re
import secrets
import uuid
from datetime import UTC, datetime, timedelta
from typing import Literal

from fastapi import APIRouter, Request, Response
from pydantic import (
    AwareDatetime,
    BaseModel,
    ConfigDict,
    Field,
    StrictBool,
    StrictFloat,
    StrictInt,
    StrictStr,
    field_validator,
    model_validator,
)
from sqlalchemy import delete, insert, select
from sqlalchemy.dialects.postgresql import insert as insert_pg
from sqlalchemy.orm import Session

from plataforma import seguridad
from plataforma.dependencias import (
    BD,
    Config,
    DispositivoActual,
    Limite,
    exigir_hueco,
    limitar_por_ip,
)
from plataforma.errores import ErrorAPI
from plataforma.modelos import Configuracion, Dispositivo, Escenario, Evento, SesionBusqueda

# Tamaño máximo de un envío: 20 búsquedas de 500 eventos. La app resume las latencias por
# búsqueda (D12) en vez de enviar un evento por fotograma.
MAX_SESIONES_POR_LOTE = 20
MAX_EVENTOS_POR_SESION = 500
MAX_CLAVES_DE_DATOS = 16
UN_DIA_MS = 24 * 60 * 60 * 1000
# Fechas de inicio admitidas: desde antes del proyecto hasta un día por delante del servidor
# (reloj del teléfono mal puesto). Fuera de ahí los paneles quedarían ilegibles.
INICIO_MINIMO = datetime(2026, 1, 1, tzinfo=UTC)
_CLAVE = re.compile(r"[a-z][a-z0-9_]{0,31}")
_CODIGO = re.compile(r"[a-z0-9_]{1,32}")

rutas = APIRouter(prefix="/v1", tags=["métricas"])


# ------------------------------------------------------------------------------ esquemas


class _Entrada(BaseModel):
    model_config = ConfigDict(extra="forbid")


class AltaDispositivo(_Entrada):
    # Identificador de hardware («iPhone15,3») y versión de la app; mismos formatos que la tabla.
    modelo: str = Field(pattern=r"^[A-Za-z0-9,._ -]{1,32}$")
    version_app: str = Field(pattern=r"^[A-Za-z0-9.()+ -]{1,24}$")


class DispositivoRegistrado(BaseModel):
    dispositivo_id: uuid.UUID
    token_dispositivo: str


class EventoEnviado(_Entrada):
    tipo: Literal["latencia", "aviso", "deteccion", "verificacion"]
    t_ms: StrictInt = Field(ge=0, le=UN_DIA_MS)  # desde el inicio de la búsqueda
    # El orden importa: un booleano no debe leerse como número.
    datos: dict[StrictStr, StrictBool | StrictInt | StrictFloat | StrictStr] = Field(
        default_factory=dict, max_length=MAX_CLAVES_DE_DATOS
    )

    @field_validator("datos")
    @classmethod
    def _solo_numeros_y_codigos(cls, datos: dict) -> dict:
        # Misma regla que la función datos_de_evento_validos de la base de datos.
        for clave, valor in datos.items():
            if not _CLAVE.fullmatch(clave):
                raise ValueError("clave de datos no válida")
            if isinstance(valor, str):
                if not _CODIGO.fullmatch(valor):
                    raise ValueError("los textos de datos deben ser códigos cortos")
            elif not isinstance(valor, bool) and not (math.isfinite(valor) and abs(valor) <= 1e12):
                raise ValueError("número fuera de rango")
        return datos


class SesionEnviada(_Entrada):
    id: uuid.UUID
    inicio: AwareDatetime  # con zona horaria: una hora «local» sin zona no se puede situar
    escenario_id: StrictInt | None = Field(default=None, ge=1, le=2**31 - 1)
    objeto_en: str | None = Field(default=None, pattern=r"^[a-z0-9 -]{1,40}$")
    origen_vector: Literal["diccionario", "codificador", "personal"]
    resultado: Literal["encontrado", "cancelado", "tiempo"]
    duracion_ms: StrictInt = Field(ge=0, le=UN_DIA_MS)
    fps_medio: float | None = Field(default=None, ge=0, le=240)
    eventos: list[EventoEnviado] = Field(default_factory=list, max_length=MAX_EVENTOS_POR_SESION)

    @model_validator(mode="after")
    def _objeto_solo_si_es_del_diccionario(self) -> "SesionEnviada":
        # Lo que el usuario dicta o describe libremente («my insulin pen») podría revelar datos
        # de salud: no debe salir del teléfono, y si llega se rechaza el envío en vez de guardarlo.
        if self.objeto_en is not None and self.origen_vector != "diccionario":
            raise ValueError("objeto_en solo se admite con origen_vector = diccionario")
        return self

    @field_validator("inicio")
    @classmethod
    def _fecha_razonable(cls, inicio: datetime) -> datetime:
        if not INICIO_MINIMO <= inicio <= seguridad.ahora() + timedelta(days=1):
            raise ValueError("fecha de inicio fuera de rango")
        return inicio


class Lote(_Entrada):
    sesiones: list[SesionEnviada] = Field(min_length=1, max_length=MAX_SESIONES_POR_LOTE)

    @model_validator(mode="after")
    def _sin_repetidas(self) -> "Lote":
        if len({s.id for s in self.sesiones}) != len(self.sesiones):
            raise ValueError("hay búsquedas repetidas en el lote")
        return self


class LoteRecibido(BaseModel):
    aceptadas: int  # búsquedas guardadas ahora
    repetidas: int  # búsquedas que ya estaban guardadas (reenvío): la app puede darlas por enviadas


class EscenarioDisponible(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    nombre: str


# -------------------------------------------------------------------------------- rutas


def recepcion_cerrada(ajustes: Config, bd: Session) -> bool:
    """Cerrada por el entorno (METRICAS_CERRADAS=1, S09) o en caliente desde el panel (A07)."""
    if ajustes.metricas_cerradas:
        return True
    valor = bd.scalar(select(Configuracion.valor).where(Configuracion.clave == "metricas_cerradas"))
    return valor is True


def _exigir_recepcion_abierta(ajustes: Config, bd: Session) -> None:
    """Al cerrar la evaluación (S09) se deja de recibir: si no, la app volvería a registrarse tras
    la purga y enviaría más. 503 y no 403: la app deja lo pendiente en el teléfono y no lo da por
    rechazado. La supresión de una instalación sigue disponible."""
    if recepcion_cerrada(ajustes, bd):
        raise ErrorAPI(503, "metricas_cerradas", "La recepción de métricas está cerrada")


@rutas.post("/dispositivos", status_code=201, response_model=DispositivoRegistrado)
def registrar_dispositivo(
    datos: AltaDispositivo,
    request: Request,
    respuesta: Response,
    bd: BD,
    ajustes: Config,
    limitador: Limite,
) -> DispositivoRegistrado:
    """Registro anónimo de una instalación. El token no caduca y solo se entrega aquí."""
    _exigir_recepcion_abierta(ajustes, bd)
    limitar_por_ip(request, limitador, "dispositivo", ajustes.dispositivos_por_hora, 3600)
    token = secrets.token_urlsafe(32)  # 256 bits: no hay nada que adivinar
    dispositivo = Dispositivo(
        hash_token=seguridad.hash_de_token(token),
        modelo=datos.modelo,
        version_app=datos.version_app,
    )
    bd.add(dispositivo)
    bd.commit()
    respuesta.headers["Cache-Control"] = "no-store"
    return DispositivoRegistrado(dispositivo_id=dispositivo.id, token_dispositivo=token)


@rutas.delete("/dispositivos/yo", status_code=204)
def suprimir_dispositivo(dispositivo_id: DispositivoActual, bd: BD) -> None:
    """Derecho de supresión de las métricas (RNF-10): borra la instalación y, por las claves
    ON DELETE CASCADE, todas sus búsquedas y eventos. No queda ni la fila del dispositivo, así
    que el token deja de valer: para volver a enviar métricas la app se registra de nuevo y es,
    para el servidor, una instalación distinta."""
    bd.execute(delete(Dispositivo).where(Dispositivo.id == dispositivo_id))
    bd.commit()


@rutas.get("/escenarios", response_model=list[EscenarioDisponible])
def leer_escenarios(_: DispositivoActual, bd: BD) -> list[Escenario]:
    """Escenarios de las pruebas de evaluación, para etiquetar las búsquedas. Los da de alta
    el supervisor en el servidor (python -m plataforma.escenarios), no la app."""
    # Los archivados desde el panel ya no se ofrecen (sus búsquedas se siguen aceptando).
    return list(
        bd.scalars(select(Escenario).where(Escenario.archivado.is_(False)).order_by(Escenario.id))
    )


@rutas.post("/metricas/lotes", response_model=LoteRecibido)
def recibir_lote(
    lote: Lote, dispositivo_id: DispositivoActual, bd: BD, ajustes: Config, limitador: Limite
) -> LoteRecibido:
    """Guarda las búsquedas del lote que aún no estuvieran guardadas, con sus eventos."""
    _exigir_recepcion_abierta(ajustes, bd)
    exigir_hueco(limitador.consumir(f"lote:{dispositivo_id}", ajustes.lotes_por_minuto, 60))

    pedidos = {s.escenario_id for s in lote.sesiones if s.escenario_id is not None}
    if pedidos:
        existentes = set(bd.scalars(select(Escenario.id).where(Escenario.id.in_(pedidos))))
        if pedidos - existentes:
            # Se rechaza el lote entero: las búsquedas siguen en el teléfono y no se guarda
            # ninguna sin la etiqueta que hace falta para la evaluación.
            raise ErrorAPI(422, "escenario_desconocido", "El lote cita un escenario que no existe")

    # ON CONFLICT DO NOTHING: una búsqueda ya guardada (por este u otro dispositivo) se omite
    # sin error y sin tocarla. RETURNING dice cuáles son nuevas; solo de esas se guardan eventos.
    nuevas = set(
        bd.scalars(
            insert_pg(SesionBusqueda)
            .values(
                [
                    {
                        "id": s.id,
                        "dispositivo_id": dispositivo_id,
                        "escenario_id": s.escenario_id,
                        "objeto_en": s.objeto_en,
                        "origen_vector": s.origen_vector,
                        "resultado": s.resultado,
                        "duracion_ms": s.duracion_ms,
                        "fps_medio": s.fps_medio,
                        "inicio": s.inicio,
                    }
                    for s in lote.sesiones
                ]
            )
            .on_conflict_do_nothing(index_elements=[SesionBusqueda.id])
            .returning(SesionBusqueda.id)
        )
    )
    eventos = [
        {"sesion_id": s.id, "tipo": e.tipo, "t_ms": e.t_ms, "datos": e.datos}
        for s in lote.sesiones
        if s.id in nuevas
        for e in s.eventos
    ]
    if eventos:
        bd.execute(insert(Evento), eventos)
    bd.commit()  # todo o nada: o se guarda el lote entero o no se guarda nada
    return LoteRecibido(aceptadas=len(nuevas), repetidas=len(lote.sesiones) - len(nuevas))
