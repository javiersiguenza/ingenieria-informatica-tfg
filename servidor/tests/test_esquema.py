# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Pruebas del modelo de datos (S01): migraciones, restricciones, borrado en cascada y
separación entre la cuenta y las métricas (RNF-10, RNF-12, AD-16)."""

import json
import uuid

import pytest
from alembic import command
from alembic.autogenerate import compare_metadata
from alembic.migration import MigrationContext
from conftest import config_alembic
from sqlalchemy import CheckConstraint, create_engine, inspect, text
from sqlalchemy.exc import DBAPIError, IntegrityError

from plataforma.modelos import Base

HASH_ARGON = "$argon2id$v=19$m=65536,t=3,p=4$c2FsdHNhbHQ$aGFzaGhhc2hoYXNoaGFzaA"
SHA = "a" * 64
TABLAS_CUENTA = {"cuenta", "token_refresco", "preferencias", "objeto_personal"}
TABLAS_METRICAS = {"dispositivo", "escenario", "sesion_busqueda", "evento"}
TABLAS_ADMIN = {"administrador", "sesion_admin", "auditoria", "configuracion"}


# ------------------------------------------------------------------------------ ayudas


def crear_cuenta(bd, email="ana@example.com") -> uuid.UUID:
    return bd.execute(
        text("INSERT INTO cuenta (email, hash_contrasena) VALUES (:e, :h) RETURNING id"),
        {"e": email, "h": HASH_ARGON},
    ).scalar_one()


def crear_dispositivo(bd, hash_token=SHA) -> uuid.UUID:
    return bd.execute(
        text(
            "INSERT INTO dispositivo (hash_token, modelo, version_app) "
            "VALUES (:h, 'iPhone15,3', '0.3.0 (12)') RETURNING id"
        ),
        {"h": hash_token},
    ).scalar_one()


def crear_sesion(bd, dispositivo, **campos) -> uuid.UUID:
    valores = {
        "id": uuid.uuid4(),
        "d": dispositivo,
        "esc": None,
        "obj": "glasses",
        "ori": "diccionario",
        "res": "encontrado",
        "dur": 15900,
        "fps": 28.5,
    } | campos
    bd.execute(
        text(
            "INSERT INTO sesion_busqueda (id, dispositivo_id, escenario_id, objeto_en, "
            "origen_vector, resultado, duracion_ms, fps_medio, inicio) "
            "VALUES (:id, :d, :esc, :obj, :ori, :res, :dur, :fps, now())"
        ),
        valores,
    )
    return valores["id"]


def crear_evento(bd, sesion, datos, tipo="latencia", t_ms=120) -> None:
    bd.execute(
        text(
            "INSERT INTO evento (sesion_id, tipo, t_ms, datos) "
            "VALUES (:s, :tipo, :t, CAST(:d AS jsonb))"
        ),
        {"s": sesion, "tipo": tipo, "t": t_ms, "d": json.dumps(datos)},
    )


def rechaza(bd, funcion, *args, **kw) -> None:
    """Comprueba que la base de datos rechaza la operación (dentro de un SAVEPOINT)."""
    with pytest.raises((IntegrityError, DBAPIError)):
        with bd.begin_nested():
            funcion(bd, *args, **kw)


# ------------------------------------------------------------------------- migraciones


def test_modelos_y_migraciones_coinciden(motor):
    """Lo que crean las migraciones es exactamente lo que describen los modelos."""
    with motor.connect() as c:
        diferencias = compare_metadata(
            MigrationContext.configure(
                c, opts={"compare_type": True, "compare_server_default": True}
            ),
            Base.metadata,
        )
    assert diferencias == []


def test_restricciones_check_coinciden(motor):
    """Alembic no compara los CHECK: se comprueba aparte que hay los mismos y con igual nombre."""
    insp = inspect(motor)
    for tabla in Base.metadata.sorted_tables:
        en_bd = {c["name"] for c in insp.get_check_constraints(tabla.name)}
        en_modelo = {str(c.name) for c in tabla.constraints if isinstance(c, CheckConstraint)}
        assert en_modelo, tabla.name
        assert en_bd == en_modelo, tabla.name


def test_migracion_reversible(url_temporal, motor):
    """downgrade deja la base de datos vacía y upgrade la vuelve a crear."""
    cfg = config_alembic(url_temporal)
    aparte = create_engine(url_temporal)
    try:
        command.downgrade(cfg, "base")
        insp = inspect(aparte)
        assert set(insp.get_table_names()) == {"alembic_version"}
        assert "panel" not in insp.get_schema_names()
    finally:
        command.upgrade(cfg, "head")
        aparte.dispose()
    assert set(inspect(motor).get_table_names()) >= TABLAS_CUENTA | TABLAS_METRICAS


# ---------------------------------------------------------------- minimización (RNF-12)


def test_cuenta_solo_guarda_email_y_hash(motor):
    columnas = {c["name"] for c in inspect(motor).get_columns("cuenta")}
    # bloqueada_en: solo la fecha en que el panel de administración la bloqueó (A04).
    assert columnas == {"id", "email", "hash_contrasena", "creada", "bloqueada_en"}


def test_ninguna_clave_relaciona_cuenta_y_metricas(motor):
    """AD-16: ni claves ajenas ni columnas cuenta_id entre los grupos de tablas. Las del panel
    de administración tampoco apuntan a ninguno de los otros dos."""
    insp = inspect(motor)
    assert (
        set(insp.get_table_names()) - {"alembic_version"}
        == TABLAS_CUENTA | TABLAS_METRICAS | TABLAS_ADMIN
    )
    for tabla in TABLAS_ADMIN:
        assert {fk["referred_table"] for fk in insp.get_foreign_keys(tabla)} <= TABLAS_ADMIN
        assert "cuenta_id" not in {c["name"] for c in insp.get_columns(tabla)}
    for tabla in TABLAS_METRICAS:
        assert {fk["referred_table"] for fk in insp.get_foreign_keys(tabla)} <= TABLAS_METRICAS
        assert "cuenta_id" not in {c["name"] for c in insp.get_columns(tabla)}
    for tabla in TABLAS_CUENTA:
        assert {fk["referred_table"] for fk in insp.get_foreign_keys(tabla)} <= TABLAS_CUENTA


def test_sin_columnas_de_datos_sensibles(motor):
    prohibidas = (
        "nombre_",
        "apellido",
        "edad",
        "nacim",
        "vision",
        "salud",
        "lat",
        "lon",
        "ubic",
        "imagen",
        "foto",
        "audio",
        "transcrip",
        "ip",
    )
    insp = inspect(motor)
    for tabla in TABLAS_CUENTA | TABLAS_METRICAS:
        for col in insp.get_columns(tabla):
            assert not col["name"].startswith(prohibidas), f"{tabla}.{col['name']}"


# ------------------------------------------------------------------------------ cuenta


def test_email_normalizado_y_unico(bd):
    crear_cuenta(bd, "ana@example.com")
    rechaza(bd, crear_cuenta, "ana@example.com")
    rechaza(bd, crear_cuenta, "Ana@Example.com")
    rechaza(bd, crear_cuenta, "sin-arroba")
    rechaza(bd, crear_cuenta, "a b@example.com")


def test_contrasena_solo_como_hash_argon2id(bd):
    def con_hash(bd, h):
        bd.execute(
            text("INSERT INTO cuenta (email, hash_contrasena) VALUES ('x@example.com', :h)"),
            {"h": h},
        )

    rechaza(bd, con_hash, "contraseña-en-claro")
    rechaza(bd, con_hash, "$2b$12$hashbcryptquenoesargon2")


def test_borrar_la_cuenta_borra_todo_lo_suyo(bd):
    """Derecho de supresión (RNF-10): borrar la cuenta arrastra tokens, preferencias y objetos."""
    cuenta = crear_cuenta(bd)
    otra = crear_cuenta(bd, "luis@example.com")
    dispositivo = crear_dispositivo(bd)
    crear_sesion(bd, dispositivo)
    for c, h in ((cuenta, "b" * 64), (otra, "c" * 64)):
        bd.execute(
            text(
                "INSERT INTO token_refresco (cuenta_id, familia_id, hash_token, caduca) "
                "VALUES (:c, gen_random_uuid(), :h, now() + interval '30 days')"
            ),
            {"c": c, "h": h},
        )
        bd.execute(text("INSERT INTO preferencias (cuenta_id) VALUES (:c)"), {"c": c})
        bd.execute(
            text(
                "INSERT INTO objeto_personal (cuenta_id, alias, descripcion_en) "
                "VALUES (:c, 'mis llaves del coche', 'black car key')"
            ),
            {"c": c},
        )

    bd.execute(text("DELETE FROM cuenta WHERE id = :c"), {"c": cuenta})

    for tabla in ("token_refresco", "preferencias", "objeto_personal"):
        restantes = bd.execute(text(f"SELECT cuenta_id FROM {tabla}")).scalars().all()
        assert restantes == [otra], tabla
    # Las métricas no dependen de ninguna cuenta: siguen ahí.
    assert bd.execute(text("SELECT count(*) FROM sesion_busqueda")).scalar_one() == 1


def test_preferencias_por_defecto_y_rangos(bd):
    cuenta = crear_cuenta(bd)
    fila = bd.execute(
        text(
            "INSERT INTO preferencias (cuenta_id) VALUES (:c) "
            "RETURNING velocidad_voz, intensidad_haptica, guia_sonora"
        ),
        {"c": cuenta},
    ).one()
    assert tuple(fila) == (0.5, 1.0, True)

    def actualizar(bd, columna, valor):
        bd.execute(text(f"UPDATE preferencias SET {columna} = :v"), {"v": valor})

    rechaza(bd, actualizar, "velocidad_voz", 1.5)
    rechaza(bd, actualizar, "intensidad_haptica", -0.1)


def test_alias_unico_por_cuenta_sin_distinguir_mayusculas(bd):
    def objeto(bd, cuenta, alias, descripcion="black glasses"):
        bd.execute(
            text(
                "INSERT INTO objeto_personal (cuenta_id, alias, descripcion_en) VALUES (:c, :a, :d)"
            ),
            {"c": cuenta, "a": alias, "d": descripcion},
        )

    ana, luis = crear_cuenta(bd), crear_cuenta(bd, "luis@example.com")
    objeto(bd, ana, "Mis gafas")
    objeto(bd, luis, "mis gafas")  # otra cuenta: permitido
    rechaza(bd, objeto, ana, "mis GAFAS")
    rechaza(bd, objeto, ana, "   ")
    rechaza(bd, objeto, ana, "otro", "x" * 121)


def test_token_de_refresco(bd):
    cuenta = crear_cuenta(bd)

    def token(bd, hash_token, caduca="now() + interval '30 days'"):
        bd.execute(
            text(
                "INSERT INTO token_refresco (cuenta_id, familia_id, hash_token, caduca) "
                f"VALUES (:c, gen_random_uuid(), :h, {caduca})"
            ),
            {"c": cuenta, "h": hash_token},
        )

    token(bd, SHA)
    rechaza(bd, token, SHA)  # repetido
    rechaza(bd, token, "token-en-claro")
    rechaza(bd, token, "d" * 64, "now() - interval '1 day'")


# ---------------------------------------------------------------------------- métricas


def test_sesion_valores_cerrados(bd):
    d = crear_dispositivo(bd)
    crear_sesion(bd, d)
    rechaza(bd, crear_sesion, d, ori="nube")
    rechaza(bd, crear_sesion, d, res="abandonado")
    rechaza(bd, crear_sesion, d, dur=-1)
    rechaza(bd, crear_sesion, d, fps=1000)
    rechaza(bd, crear_sesion, uuid.uuid4())  # dispositivo inexistente


def test_lo_buscado_solo_se_guarda_si_es_del_diccionario(bd):
    """Una descripción libre («my insulin pen») podría revelar datos de salud: no se admite."""
    d = crear_dispositivo(bd)
    crear_sesion(bd, d, ori="codificador", obj=None)
    crear_sesion(bd, d, ori="personal", obj=None)
    crear_sesion(bd, d, ori="diccionario", obj="remote control")
    rechaza(bd, crear_sesion, d, ori="codificador", obj="my insulin pen")
    rechaza(bd, crear_sesion, d, ori="personal", obj="keys")
    rechaza(bd, crear_sesion, d, ori="diccionario", obj="Texto libre, con signos.")


def test_reenviar_una_sesion_no_la_duplica(bd):
    d = crear_dispositivo(bd)
    sesion = crear_sesion(bd, d)
    rechaza(bd, crear_sesion, d, id=sesion)


@pytest.mark.parametrize(
    "datos",
    [
        {},
        {"detector_ms": 13.1, "preparacion_ms": 4},
        {"codigo": "obstaculo_mesa", "distancia_m": 0.42, "peligro": True},
    ],
)
def test_evento_datos_admitidos(bd, datos):
    crear_evento(bd, crear_sesion(bd, crear_dispositivo(bd)), datos)


@pytest.mark.parametrize(
    "datos",
    [
        {"texto": "Hay una caja de pastillas en la mesa"},  # texto libre
        {"codigo": "Con Mayúsculas"},
        {"anidado": {"a": 1}},
        {"lista": [1, 2]},
        {"nulo": None},
        {"Clave": 1},
        {f"c{i}": i for i in range(17)},  # demasiadas claves
        [1, 2, 3],
        "cadena",
    ],
)
def test_evento_datos_rechazados(bd, datos):
    sesion = crear_sesion(bd, crear_dispositivo(bd))
    rechaza(bd, crear_evento, sesion, datos)


def test_evento_tipo_y_tiempo(bd):
    sesion = crear_sesion(bd, crear_dispositivo(bd))
    rechaza(bd, crear_evento, sesion, {}, tipo="otro")
    rechaza(bd, crear_evento, sesion, {}, t_ms=-5)


def test_borrados_en_metricas(bd):
    d = crear_dispositivo(bd)
    esc = bd.execute(
        text("INSERT INTO escenario (nombre) VALUES ('gafas sobre la mesa') RETURNING id")
    ).scalar_one()
    sesion = crear_sesion(bd, d, esc=esc)
    crear_evento(bd, sesion, {"detector_ms": 13})

    # Borrar un escenario no borra sus búsquedas: quedan sin escenario.
    bd.execute(text("DELETE FROM escenario WHERE id = :e"), {"e": esc})
    assert bd.execute(text("SELECT escenario_id FROM sesion_busqueda")).scalar_one() is None

    # Borrar una instalación borra sus búsquedas y eventos.
    bd.execute(text("DELETE FROM dispositivo WHERE id = :d"), {"d": d})
    assert bd.execute(text("SELECT count(*) FROM sesion_busqueda")).scalar_one() == 0
    assert bd.execute(text("SELECT count(*) FROM evento")).scalar_one() == 0


# --------------------------------------------------------------- vistas del panel (AD-16)


def test_rol_del_panel_solo_lee_las_vistas(bd):
    crear_cuenta(bd)
    d = crear_dispositivo(bd)
    esc = bd.execute(
        text("INSERT INTO escenario (nombre) VALUES ('mando en el sofá') RETURNING id")
    ).scalar_one()
    sesion = crear_sesion(bd, d, esc=esc)
    crear_evento(bd, sesion, {"detector_ms": 13}, t_ms=2000)

    bd.execute(text("SET LOCAL ROLE panel_lectura"))

    fila = bd.execute(text("SELECT modelo, escenario, resultado FROM panel.sesiones")).one()
    assert tuple(fila) == ("iPhone15,3", "mando en el sofá", "encontrado")
    desfase = bd.execute(
        text(
            "SELECT extract(epoch FROM e.momento - s.inicio) "
            "FROM panel.eventos e JOIN panel.sesiones s ON s.id = e.sesion_id"
        )
    ).scalar_one()
    assert float(desfase) == pytest.approx(2.0)

    def leer(bd, tabla):
        bd.execute(text(f"SELECT * FROM {tabla} LIMIT 1"))

    for tabla in ("cuenta", "token_refresco", "preferencias", "objeto_personal", "dispositivo"):
        rechaza(bd, leer, tabla)

    def escribir(bd):
        bd.execute(text("DELETE FROM panel.sesiones"))

    rechaza(bd, escribir)


def test_las_vistas_no_exponen_tokens_ni_datos_de_cuenta(motor):
    insp = inspect(motor)
    vistas = set(insp.get_view_names(schema="panel"))
    assert vistas == {
        "sesiones",
        "eventos",
        # migración 0002 (S04)
        "busquedas",
        "latencias",
        "detecciones",
        "avisos",
        "verificaciones",
        # migración 0004 (panel de administración)
        "cuentas",
        "sesiones_de_cuenta",
        "instalaciones",
        "recepciones",
        "escenarios",
        "almacenamiento",
    }
    for vista in vistas:
        columnas = {c["name"] for c in insp.get_columns(vista, schema="panel")}
        assert not columnas & {"hash_token", "email", "hash_contrasena", "cuenta_id"}
