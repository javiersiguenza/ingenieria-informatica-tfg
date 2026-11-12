# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Lo que la cuenta opcional sincroniza entre instalaciones (RF-19): preferencias y vocabulario.

Rutas de arquitectura.md §8.2, todas con token de acceso y siempre sobre «yo»: la cuenta sale del
token, nunca de la URL ni del cuerpo, así que no hay forma de pedir los datos de otra cuenta.

- Preferencias: una fila por cuenta, que se crea en el primer PUT. Gana la última escritura.
- Vocabulario personal (RF-15): alias en español + descripción en inglés. El identificador lo
  genera la app (funciona sin conexión y sincroniza después): repetir un PUT no duplica nada.
  No viajan vectores ni fotos; el vector se recalcula en cada teléfono con el codificador.
"""

import unicodedata
import uuid
from datetime import datetime
from typing import Annotated

from fastapi import APIRouter, Response
from pydantic import AfterValidator, BaseModel, ConfigDict, Field, StrictBool
from sqlalchemy import delete, func, select
from sqlalchemy.exc import IntegrityError

from plataforma.dependencias import BD, AccesoActual
from plataforma.errores import ErrorAPI
from plataforma.modelos import ObjetoPersonal, Preferencias

# Tope de objetos personales por cuenta: sobra para una persona y acota lo que ocupa una cuenta.
MAX_OBJETOS = 200
# Valores de una instalación nueva; los mismos que los valores por defecto de la tabla.
VELOCIDAD_VOZ, INTENSIDAD_HAPTICA, GUIA_SONORA = 0.5, 1.0, True

rutas = APIRouter(prefix="/v1/cuentas/yo", tags=["sincronización"])


# ------------------------------------------------------------------------------ esquemas


def _texto_limpio(valor: str) -> str:
    """Sin espacios en los extremos ni caracteres de control (saltos de línea, nulos…)."""
    texto = valor.strip()
    if not texto or any(unicodedata.category(c).startswith("C") for c in texto):
        raise ValueError("texto vacío o con caracteres de control")
    return texto


class DatosPreferencias(BaseModel):
    model_config = ConfigDict(extra="forbid")

    velocidad_voz: float = Field(ge=0, le=1)
    intensidad_haptica: float = Field(ge=0, le=1)
    guia_sonora: StrictBool


class PreferenciasGuardadas(DatosPreferencias):
    # Nulo mientras la cuenta no haya guardado nada: los valores son entonces los de fábrica.
    actualizada: datetime | None


class DatosObjeto(BaseModel):
    model_config = ConfigDict(extra="forbid")

    # Mismas longitudes que los CHECK de la tabla objeto_personal.
    alias: Annotated[str, Field(max_length=80), AfterValidator(_texto_limpio)]
    descripcion_en: Annotated[str, Field(max_length=120), AfterValidator(_texto_limpio)]


class ObjetoGuardado(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    alias: str
    descripcion_en: str
    actualizado: datetime


# --------------------------------------------------------------------------- preferencias


def _preferencias(fila: Preferencias | None) -> PreferenciasGuardadas:
    if fila is None:
        return PreferenciasGuardadas(
            velocidad_voz=VELOCIDAD_VOZ,
            intensidad_haptica=INTENSIDAD_HAPTICA,
            guia_sonora=GUIA_SONORA,
            actualizada=None,
        )
    return PreferenciasGuardadas(
        velocidad_voz=fila.velocidad_voz,
        intensidad_haptica=fila.intensidad_haptica,
        guia_sonora=fila.guia_sonora,
        actualizada=fila.actualizada,
    )


@rutas.get("/preferencias", response_model=PreferenciasGuardadas)
def leer_preferencias(acceso: AccesoActual, bd: BD) -> PreferenciasGuardadas:
    return _preferencias(bd.get(Preferencias, acceso.cuenta_id))


@rutas.put("/preferencias", response_model=PreferenciasGuardadas)
def guardar_preferencias(
    datos: DatosPreferencias, acceso: AccesoActual, bd: BD
) -> PreferenciasGuardadas:
    """Sustituye las tres preferencias a la vez (no hay actualización parcial)."""
    fila = bd.get(Preferencias, acceso.cuenta_id, with_for_update=True)
    if fila is None:
        fila = Preferencias(cuenta_id=acceso.cuenta_id)
        bd.add(fila)
    fila.velocidad_voz = datos.velocidad_voz
    fila.intensidad_haptica = datos.intensidad_haptica
    fila.guia_sonora = datos.guia_sonora
    fila.actualizada = func.now()  # también si los valores no cambian: es la fecha del guardado
    try:
        bd.commit()
    except IntegrityError:
        # Dos primeros guardados simultáneos de la misma cuenta, o cuenta borrada entretanto.
        raise ErrorAPI(409, "conflicto", "Vuelve a intentarlo") from None
    bd.refresh(fila)
    return _preferencias(fila)


# ---------------------------------------------------------------------------- vocabulario


@rutas.get("/vocabulario", response_model=list[ObjetoGuardado])
def leer_vocabulario(acceso: AccesoActual, bd: BD) -> list[ObjetoPersonal]:
    return list(
        bd.scalars(
            select(ObjetoPersonal)
            .where(ObjetoPersonal.cuenta_id == acceso.cuenta_id)
            .order_by(func.lower(ObjetoPersonal.alias), ObjetoPersonal.id)
        )
    )


@rutas.put("/vocabulario/{objeto_id}", response_model=ObjetoGuardado)
def guardar_objeto(
    objeto_id: uuid.UUID, datos: DatosObjeto, respuesta: Response, acceso: AccesoActual, bd: BD
) -> ObjetoPersonal:
    """Crea (201) o sustituye (200) el objeto personal con ese identificador."""
    objeto = bd.get(ObjetoPersonal, objeto_id, with_for_update=True)
    if objeto is not None and objeto.cuenta_id != acceso.cuenta_id:
        # El identificador ya es de otra cuenta (o lo ha elegido alguien a propósito): no se
        # toca el objeto ajeno ni se enseña nada de él.
        raise ErrorAPI(409, "identificador_en_uso", "Genera otro identificador para el objeto")
    if objeto is None:
        total = bd.scalar(
            select(func.count())
            .select_from(ObjetoPersonal)
            .where(ObjetoPersonal.cuenta_id == acceso.cuenta_id)
        )
        if total >= MAX_OBJETOS:
            raise ErrorAPI(
                409, "vocabulario_lleno", f"El vocabulario admite {MAX_OBJETOS} objetos como mucho"
            )
        objeto = ObjetoPersonal(id=objeto_id, cuenta_id=acceso.cuenta_id)
        bd.add(objeto)
        respuesta.status_code = 201
    objeto.alias = datos.alias
    objeto.descripcion_en = datos.descripcion_en
    objeto.actualizado = func.now()
    try:
        bd.commit()
    except IntegrityError:
        # Único caso esperable: otro objeto de la cuenta ya usa ese alias (sin distinguir
        # mayúsculas). Con dos objetos llamados igual la app no sabría cuál buscar.
        raise ErrorAPI(409, "alias_en_uso", "Ya tienes un objeto con ese nombre") from None
    bd.refresh(objeto)
    return objeto


@rutas.delete("/vocabulario/{objeto_id}", status_code=204)
def borrar_objeto(objeto_id: uuid.UUID, acceso: AccesoActual, bd: BD) -> None:
    """Borra el objeto si es de la cuenta. Responde 204 también si ya no existía (idempotente)."""
    bd.execute(
        delete(ObjetoPersonal).where(
            ObjetoPersonal.id == objeto_id, ObjetoPersonal.cuenta_id == acceso.cuenta_id
        )
    )
    bd.commit()
