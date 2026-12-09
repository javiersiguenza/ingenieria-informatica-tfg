# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Modelo de datos físico de la plataforma (PostgreSQL), a partir del E-R de arquitectura.md §8.3.

Hay dos grupos de tablas **sin ninguna clave que los relacione** (AD-16, RNF-10):

- Cuenta (opcional, RF-14/RF-19): cuenta, token_refresco, preferencias, objeto_personal.
- Métricas seudónimas por instalación (RF-10): dispositivo, escenario, sesion_busqueda, evento.

Minimización (RNF-12): de la persona solo se guarda el email y el hash Argon2id de la contraseña.
No hay nombre, edad, datos de salud, ubicación, imágenes, audio ni texto libre en las métricas.
Las restricciones CHECK repiten en la base de datos lo que la API valida (defensa en profundidad).

El esquema real lo crean las migraciones de Alembic (migraciones/versions); una prueba comprueba
que coinciden con estos modelos.
"""

import uuid
from datetime import datetime

from sqlalchemy import (
    REAL,
    BigInteger,
    Boolean,
    CheckConstraint,
    ForeignKey,
    Identity,
    Index,
    Integer,
    MetaData,
    Text,
    func,
    text,
)
from sqlalchemy.dialects.postgresql import JSONB, TIMESTAMP, UUID
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column

# Nombres de restricciones estables y predecibles (los usan las migraciones y las pruebas).
CONVENCION = {
    "pk": "pk_%(table_name)s",
    "fk": "fk_%(table_name)s_%(column_0_name)s",
    "uq": "uq_%(table_name)s_%(column_0_name)s",
    "ck": "ck_%(table_name)s_%(constraint_name)s",
    "ix": "ix_%(table_name)s_%(column_0_name)s",
}

ORIGENES_VECTOR = ("diccionario", "codificador", "personal")
RESULTADOS = ("encontrado", "cancelado", "tiempo")
TIPOS_EVENTO = ("latencia", "aviso", "deteccion", "verificacion")
# Panel de administración (A01): motivos para apartar una búsqueda del análisis, acciones que se
# auditan y ajustes que se cambian en caliente. Listas cerradas: la BD rechaza cualquier otro valor.
MOTIVOS_EXCLUSION = ("segundo_plano", "prueba_fallida", "error_protocolo", "duplicada", "otro")
ACCIONES_AUDITADAS = (
    "entrar",
    "entrar_fallido",
    "salir",
    "cuenta_bloquear",
    "cuenta_desbloquear",
    "cuenta_cerrar_sesiones",
    "cuenta_borrar",
    "cuenta_ver_email",
    "cuenta_exportar",
    "instalacion_borrar",
    "escenario_crear",
    "escenario_renombrar",
    "escenario_archivar",
    "escenario_restaurar",
    "busqueda_excluir",
    "busqueda_incluir",
    "evaluacion_exportar",
    "metricas_cerrar",
    "metricas_abrir",
    "configuracion_app",
    "copia_pedir",
)
# Las tres «app_…» son la configuración remota que lee la app (A08).
CLAVES_CONFIGURACION = (
    "metricas_cerradas",
    "app_mantenimiento",
    "app_version_minima",
    "app_comprobacion_vlm",
)


def _lista_sql(valores: tuple[str, ...]) -> str:
    return ", ".join(f"'{v}'" for v in valores)


class Base(DeclarativeBase):
    metadata = MetaData(naming_convention=CONVENCION)


def _uuid_pk(**kw) -> Mapped[uuid.UUID]:
    return mapped_column(
        UUID(as_uuid=True), primary_key=True, server_default=text("gen_random_uuid()"), **kw
    )


def _ahora(**kw) -> Mapped[datetime]:
    return mapped_column(TIMESTAMP(timezone=True), nullable=False, server_default=func.now(), **kw)


# --------------------------------------------------------------------------- cuenta (opcional)


class Cuenta(Base):
    """Cuenta opcional. Únicos datos personales del sistema: email y hash de la contraseña."""

    __tablename__ = "cuenta"

    id: Mapped[uuid.UUID] = _uuid_pk()
    email: Mapped[str] = mapped_column(Text, nullable=False, unique=True)
    hash_contrasena: Mapped[str] = mapped_column(Text, nullable=False)
    creada: Mapped[datetime] = _ahora()
    # Bloqueada desde el panel de administración: no puede iniciar sesión ni refrescar (A04).
    bloqueada_en: Mapped[datetime | None] = mapped_column(TIMESTAMP(timezone=True))

    __table_args__ = (
        # Siempre en minúsculas: la unicidad no depende de mayúsculas y no hace falta citext.
        CheckConstraint(
            "email = lower(email) AND char_length(email) <= 254 AND email ~ '^[^@ ]+@[^@ ]+$'",
            name="email_normalizado",
        ),
        # La base de datos rechaza cualquier cosa que no sea un hash Argon2id (nunca texto claro).
        CheckConstraint("left(hash_contrasena, 10) = '$argon2id$'", name="hash_argon2id"),
    )


class TokenRefresco(Base):
    """Token de refresco rotatorio (AD-15). Solo se guarda su SHA-256, nunca el token."""

    __tablename__ = "token_refresco"

    id: Mapped[uuid.UUID] = _uuid_pk()
    cuenta_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("cuenta.id", ondelete="CASCADE"), nullable=False, index=True
    )
    # Todos los tokens nacidos de un mismo inicio de sesión comparten familia: si se presenta uno
    # ya rotado (posible robo) se revoca la familia entera.
    familia_id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), nullable=False, index=True)
    hash_token: Mapped[str] = mapped_column(Text, nullable=False, unique=True)
    creado: Mapped[datetime] = _ahora()
    caduca: Mapped[datetime] = mapped_column(TIMESTAMP(timezone=True), nullable=False, index=True)
    revocado: Mapped[datetime | None] = mapped_column(TIMESTAMP(timezone=True))

    __table_args__ = (
        CheckConstraint("hash_token ~ '^[0-9a-f]{64}$'", name="hash_sha256"),
        CheckConstraint("caduca > creado", name="caducidad_posterior"),
    )


class Preferencias(Base):
    """Preferencias sincronizadas (RF-19). Como mucho una fila por cuenta."""

    __tablename__ = "preferencias"

    cuenta_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("cuenta.id", ondelete="CASCADE"), primary_key=True
    )
    velocidad_voz: Mapped[float] = mapped_column(REAL, nullable=False, server_default=text("0.5"))
    intensidad_haptica: Mapped[float] = mapped_column(
        REAL, nullable=False, server_default=text("1.0")
    )
    guia_sonora: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=text("true"))
    actualizada: Mapped[datetime] = _ahora(onupdate=func.now())

    __table_args__ = (
        CheckConstraint("velocidad_voz BETWEEN 0 AND 1", name="velocidad_voz_rango"),
        CheckConstraint("intensidad_haptica BETWEEN 0 AND 1", name="intensidad_haptica_rango"),
    )


class ObjetoPersonal(Base):
    """Vocabulario personal (RF-15/RF-19): alias y descripción en inglés, sin vectores ni fotos."""

    __tablename__ = "objeto_personal"

    id: Mapped[uuid.UUID] = _uuid_pk()
    cuenta_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("cuenta.id", ondelete="CASCADE"), nullable=False
    )
    alias: Mapped[str] = mapped_column(Text, nullable=False)
    descripcion_en: Mapped[str] = mapped_column(Text, nullable=False)
    creado: Mapped[datetime] = _ahora()
    actualizado: Mapped[datetime] = _ahora(onupdate=func.now())

    __table_args__ = (
        CheckConstraint("char_length(btrim(alias)) BETWEEN 1 AND 80", name="alias_longitud"),
        CheckConstraint(
            "char_length(btrim(descripcion_en)) BETWEEN 1 AND 120", name="descripcion_longitud"
        ),
        # Un alias por cuenta, sin distinguir mayúsculas (también sirve de índice por cuenta).
        Index("uq_objeto_personal_cuenta_alias", "cuenta_id", text("lower(alias)"), unique=True),
    )


# ------------------------------------------------------------- métricas seudónimas (sin cuenta)


class Dispositivo(Base):
    """Instalación de la app. Identificador aleatorio sin relación alguna con la cuenta (AD-16)."""

    __tablename__ = "dispositivo"

    id: Mapped[uuid.UUID] = _uuid_pk()
    # SHA-256 del token de dispositivo que autentica los envíos de métricas.
    hash_token: Mapped[str] = mapped_column(Text, nullable=False, unique=True)
    modelo: Mapped[str] = mapped_column(Text, nullable=False)  # p. ej. «iPhone15,3»
    version_app: Mapped[str] = mapped_column(Text, nullable=False)
    registrado: Mapped[datetime] = _ahora()

    __table_args__ = (
        CheckConstraint("hash_token ~ '^[0-9a-f]{64}$'", name="hash_sha256"),
        CheckConstraint("modelo ~ '^[A-Za-z0-9,._ -]{1,32}$'", name="modelo_formato"),
        CheckConstraint("version_app ~ '^[A-Za-z0-9.()+ -]{1,24}$'", name="version_formato"),
    )


class Escenario(Base):
    """Escenario de las pruebas de evaluación (V05), p. ej. «gafas sobre la mesa»."""

    __tablename__ = "escenario"

    id: Mapped[int] = mapped_column(Integer, Identity(always=True), primary_key=True)
    nombre: Mapped[str] = mapped_column(Text, nullable=False, unique=True)
    # Archivado desde el panel: la app ya no lo ofrece, pero sus búsquedas se conservan.
    archivado: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=text("false"))

    __table_args__ = (
        CheckConstraint("char_length(btrim(nombre)) BETWEEN 1 AND 120", name="nombre_longitud"),
    )


class SesionBusqueda(Base):
    """Una búsqueda de principio a fin. El id lo genera la app: reenviar un lote no duplica."""

    __tablename__ = "sesion_busqueda"

    id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), primary_key=True)
    dispositivo_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("dispositivo.id", ondelete="CASCADE"), nullable=False, index=True
    )
    escenario_id: Mapped[int | None] = mapped_column(
        ForeignKey("escenario.id", ondelete="SET NULL"), index=True
    )
    # Solo se guarda lo buscado si es una entrada del diccionario (lista cerrada). Lo que el
    # usuario escribe o describe libremente no sale del teléfono: podría revelar datos de salud.
    objeto_en: Mapped[str | None] = mapped_column(Text)
    origen_vector: Mapped[str] = mapped_column(Text, nullable=False)
    resultado: Mapped[str] = mapped_column(Text, nullable=False)
    duracion_ms: Mapped[int] = mapped_column(Integer, nullable=False)
    fps_medio: Mapped[float | None] = mapped_column(REAL)
    inicio: Mapped[datetime] = mapped_column(TIMESTAMP(timezone=True), nullable=False, index=True)
    recibida: Mapped[datetime] = _ahora()
    # Apartada del análisis desde el panel (A03): no se borra, pero los paneles y las
    # exportaciones no la cuentan. Solo un motivo de la lista cerrada, sin texto libre.
    motivo_exclusion: Mapped[str | None] = mapped_column(Text)

    __table_args__ = (
        CheckConstraint(f"origen_vector IN ({_lista_sql(ORIGENES_VECTOR)})", name="origen_valido"),
        CheckConstraint(f"resultado IN ({_lista_sql(RESULTADOS)})", name="resultado_valido"),
        CheckConstraint(
            "objeto_en IS NULL OR "
            "(origen_vector = 'diccionario' AND objeto_en ~ '^[a-z0-9 -]{1,40}$')",
            name="objeto_solo_diccionario",
        ),
        CheckConstraint("duracion_ms >= 0", name="duracion_no_negativa"),
        CheckConstraint("fps_medio IS NULL OR fps_medio BETWEEN 0 AND 240", name="fps_rango"),
        CheckConstraint(
            f"motivo_exclusion IS NULL OR motivo_exclusion IN ({_lista_sql(MOTIVOS_EXCLUSION)})",
            name="motivo_exclusion_valido",
        ),
    )


class Evento(Base):
    """Evento dentro de una búsqueda. «datos» solo admite números, booleanos y códigos cerrados."""

    __tablename__ = "evento"

    id: Mapped[int] = mapped_column(BigInteger, Identity(always=True), primary_key=True)
    sesion_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("sesion_busqueda.id", ondelete="CASCADE"), nullable=False
    )
    tipo: Mapped[str] = mapped_column(Text, nullable=False)
    t_ms: Mapped[int] = mapped_column(Integer, nullable=False)  # desde el inicio de la búsqueda
    datos: Mapped[dict] = mapped_column(JSONB, nullable=False, server_default=text("'{}'::jsonb"))

    __table_args__ = (
        CheckConstraint(f"tipo IN ({_lista_sql(TIPOS_EVENTO)})", name="tipo_valido"),
        CheckConstraint("t_ms >= 0", name="t_no_negativo"),
        # Función definida en la migración inicial.
        CheckConstraint("datos_de_evento_validos(datos)", name="datos_validos"),
        Index("ix_evento_sesion_id_t_ms", "sesion_id", "t_ms"),
        Index("ix_evento_tipo", "tipo"),
    )


# ------------------------------------------------------- panel de administración (A01–A04)
# Tercer grupo de tablas, sin claves hacia las cuentas ni hacia las métricas: un administrador
# no es una cuenta de la app y la auditoría guarda los identificadores como texto.


class Administrador(Base):
    """Administrador del panel. Se crea solo por consola (plataforma.admin.consola), con el
    usuario propietario de la base de datos: el panel no puede dar de alta administradores."""

    __tablename__ = "administrador"

    id: Mapped[int] = mapped_column(Integer, Identity(always=True), primary_key=True)
    usuario: Mapped[str] = mapped_column(Text, nullable=False, unique=True)
    hash_contrasena: Mapped[str] = mapped_column(Text, nullable=False)
    # Secreto TOTP cifrado con ADMIN_CLAVE_CIFRADO (Fernet): una copia de la BD no basta.
    totp_cifrado: Mapped[str] = mapped_column(Text, nullable=False)
    # Último paso de 30 s aceptado: un código ya usado no vale dos veces (RFC 6238 §5.2).
    totp_ultimo_paso: Mapped[int] = mapped_column(
        BigInteger, nullable=False, server_default=text("0")
    )
    # SHA-256 de los códigos de recuperación que quedan sin usar.
    codigos_recuperacion: Mapped[list] = mapped_column(
        JSONB, nullable=False, server_default=text("'[]'::jsonb")
    )
    fallos: Mapped[int] = mapped_column(Integer, nullable=False, server_default=text("0"))
    bloqueado_hasta: Mapped[datetime | None] = mapped_column(TIMESTAMP(timezone=True))
    creado: Mapped[datetime] = _ahora()
    ultimo_acceso: Mapped[datetime | None] = mapped_column(TIMESTAMP(timezone=True))
    activo: Mapped[bool] = mapped_column(Boolean, nullable=False, server_default=text("true"))

    __table_args__ = (
        CheckConstraint("usuario ~ '^[a-z][a-z0-9_.-]{2,31}$'", name="usuario_formato"),
        CheckConstraint("left(hash_contrasena, 10) = '$argon2id$'", name="hash_argon2id"),
        CheckConstraint("jsonb_typeof(codigos_recuperacion) = 'array'", name="codigos_lista"),
        CheckConstraint("fallos >= 0", name="fallos_no_negativo"),
    )


class SesionAdmin(Base):
    """Sesión del panel. Solo se guarda el SHA-256 del identificador de la cookie."""

    __tablename__ = "sesion_admin"

    hash_id: Mapped[str] = mapped_column(Text, primary_key=True)
    administrador_id: Mapped[int] = mapped_column(
        ForeignKey("administrador.id", ondelete="CASCADE"), nullable=False, index=True
    )
    creada: Mapped[datetime] = _ahora()
    ultimo_uso: Mapped[datetime] = _ahora()
    caduca: Mapped[datetime] = mapped_column(TIMESTAMP(timezone=True), nullable=False)
    # Hasta cuándo las acciones críticas no piden otro código (migración 0006).
    verificada_hasta: Mapped[datetime | None] = mapped_column(TIMESTAMP(timezone=True))

    __table_args__ = (
        CheckConstraint("hash_id ~ '^[0-9a-f]{64}$'", name="hash_sha256"),
        CheckConstraint("caduca > creada", name="caducidad_posterior"),
    )


class Auditoria(Base):
    """Registro de lo que se hace en el panel. Solo admite INSERT: un disparador de la migración
    0005 rechaza UPDATE y DELETE incluso al propietario (salvo que lo desactive a propósito)."""

    __tablename__ = "auditoria"

    id: Mapped[int] = mapped_column(BigInteger, Identity(always=True), primary_key=True)
    momento: Mapped[datetime] = _ahora(index=True)
    # Sin clave ajena: la entrada sobrevive aunque el administrador se borre.
    administrador: Mapped[str | None] = mapped_column(Text)
    accion: Mapped[str] = mapped_column(Text, nullable=False)
    objetivo: Mapped[str | None] = mapped_column(Text)
    motivo: Mapped[str | None] = mapped_column(Text)
    resultado: Mapped[str] = mapped_column(Text, nullable=False)
    ip: Mapped[str | None] = mapped_column(Text)

    __table_args__ = (
        CheckConstraint(f"accion IN ({_lista_sql(ACCIONES_AUDITADAS)})", name="accion_valida"),
        CheckConstraint("resultado IN ('ok', 'rechazado', 'error')", name="resultado_valido"),
        CheckConstraint(
            "objetivo IS NULL OR char_length(objetivo) <= 120", name="objetivo_longitud"
        ),
        CheckConstraint("motivo IS NULL OR char_length(motivo) <= 300", name="motivo_longitud"),
    )


class Configuracion(Base):
    """Ajustes que se cambian en caliente desde el panel y que la API lee en cada petición."""

    __tablename__ = "configuracion"

    clave: Mapped[str] = mapped_column(Text, primary_key=True)
    valor: Mapped[dict] = mapped_column(JSONB, nullable=False)
    modificado: Mapped[datetime] = _ahora()
    modificado_por: Mapped[str | None] = mapped_column(Text)

    __table_args__ = (
        CheckConstraint(f"clave IN ({_lista_sql(CLAVES_CONFIGURACION)})", name="clave_valida"),
    )
