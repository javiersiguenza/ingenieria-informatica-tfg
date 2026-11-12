# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Pruebas de los paneles de Grafana (S04, RF-11) contra un PostgreSQL real: las vistas de la
migración 0002, el usuario de solo lectura, los datos de ejemplo y cada consulta de cada panel.

No arrancan Grafana: comprueban lo que se le entrega (JSON y aprovisionamiento) y ejecutan sus
consultas con las macros de Grafana sustituidas, con el mismo usuario con el que él se conecta.
"""

import json
import re
import uuid
from datetime import UTC, datetime, timedelta
from pathlib import Path

import pytest
from conftest import consulta
from sqlalchemy import create_engine, text
from sqlalchemy.engine import make_url
from sqlalchemy.exc import DBAPIError
from test_metricas import LOTES, portador, registrar

from plataforma import ejemplo, escenarios, lector, paneles

GRAFANA = Path(__file__).resolve().parent.parent / "grafana"
TABLEROS = {nombre: json.loads(contenido) for nombre, contenido in paneles.generar().items()}
CONSULTAS = [
    pytest.param(panel["targets"][0]["rawSql"], id=f"{fichero}:{panel['title']}")
    for fichero, tablero in TABLEROS.items()
    for panel in tablero["panels"]
] + [
    pytest.param(variable["query"], id=f"{fichero}:variable {variable['name']}")
    for fichero, tablero in TABLEROS.items()
    for variable in tablero["templating"]["list"]
]
VISTAS = {"busquedas", "latencias", "detecciones", "avisos", "verificaciones"}


def sql_de_grafana(sql: str, busqueda: str = "", **variables: str) -> str:
    """Sustituye las macros y variables como lo haría Grafana. Una variable de varios valores se
    inserta como lista entre comillas, y «Todos» como el valor fijado en allValue."""
    sql = re.sub(
        r"\$__timeFilter\((\w+)\)",
        r"\1 BETWEEN now() - interval '90 days' AND now() + interval '1 day'",
        sql,
    )
    sql = re.sub(r"\$__timeGroup\((\w+), '1d'\)", r"date_trunc('day', \1)", sql)
    for nombre in ("escenario", "modelo", "version"):
        sql = sql.replace(f"${nombre}", variables.get(nombre, paneles.TODOS))
    sql = sql.replace("$busqueda", busqueda)
    assert "$" not in sql, f"queda una macro o variable sin sustituir: {sql}"
    return sql


@pytest.fixture(scope="module")
def motor_lector(motor):
    """Conexión a la base de datos temporal con un usuario creado por plataforma.lector. Los
    roles son globales al servidor PostgreSQL: se le da un nombre único y se borra al acabar."""
    usuario, clave = f"lector_prueba_{uuid.uuid4().hex[:10]}", "clave-de-pruebas-0123456789"
    lector.crear(motor, usuario, clave)
    como_lector = create_engine(motor.url.set(username=usuario, password=clave))
    try:
        yield como_lector
    finally:
        como_lector.dispose()
        with motor.begin() as conexion:
            conexion.execute(text(f'DROP ROLE "{usuario}"'))


@pytest.fixture
def con_ejemplo(motor):
    ejemplo.cargar(motor, busquedas=60, semilla=7)
    yield
    ejemplo.borrar(motor)


# ---------------------------------------------------------------- vistas (migración 0002)


def test_las_vistas_resumen_lo_que_envio_la_app(api, motor):
    movil = portador(registrar(api))
    escenario = escenarios.crear(motor, "gafas sobre la mesa")
    con_todo, sin_nada = str(uuid.uuid4()), str(uuid.uuid4())
    inicio = (datetime.now(UTC) - timedelta(minutes=5)).isoformat()
    comun = {"inicio": inicio, "origen_vector": "diccionario", "duracion_ms": 18400}
    lote = [
        comun
        | {
            "id": con_todo,
            "escenario_id": escenario,
            "objeto_en": "glasses",
            "resultado": "encontrado",
            "fps_medio": 28.5,
            "eventos": [
                {"tipo": "deteccion", "t_ms": 9000, "datos": {"hito": "recuperado"}},
                {"tipo": "deteccion", "t_ms": 2100, "datos": {"hito": "localizado"}},
                {"tipo": "deteccion", "t_ms": 7000, "datos": {"hito": "perdido"}},
                {"tipo": "deteccion", "t_ms": 9500, "datos": {"hito": "localizado"}},
                {"tipo": "aviso", "t_ms": 5200, "datos": {"nivel": "peligro", "clase": "mesa"}},
                {"tipo": "aviso", "t_ms": 6000, "datos": {"nivel": "precaucion"}},
                {
                    "tipo": "latencia",
                    "t_ms": 18400,
                    "datos": {
                        "etapa": "total",
                        "n": 512,
                        "p50_ms": 31.5,
                        "p95_ms": 48,
                        "max_ms": 90,
                    },
                },
                {
                    "tipo": "verificacion",
                    "t_ms": 3000,
                    "datos": {"metodo": "tamano", "veredicto": "rechazado"},
                },
            ],
        },
        comun | {"id": sin_nada, "resultado": "cancelado"},
    ]
    assert api.post(LOTES, json={"sesiones": lote}, headers=movil).status_code == 200

    filas = consulta(
        motor,
        "SELECT id::text, escenario, modelo, version_app, localizado_ms, avisos, avisos_peligro, "
        "perdidas FROM panel.busquedas ORDER BY avisos DESC",
    )
    assert filas == [
        (con_todo, "gafas sobre la mesa", "iPhone15,3", "1.0 (12)", 2100, 2, 1, 1),
        (sin_nada, "(sin escenario)", "iPhone15,3", "1.0 (12)", None, 0, 0, 0),
    ]
    assert consulta(
        motor,
        "SELECT escenario, etapa, fotogramas, media_ms, p50_ms, p95_ms, max_ms, "
        "extract(epoch FROM momento - inicio)::float8 FROM panel.latencias",
    ) == [("gafas sobre la mesa", "total", 512.0, None, 31.5, 48.0, 90.0, 18.4)]
    assert consulta(motor, "SELECT nivel, clase, distancia_m FROM panel.avisos ORDER BY t_ms") == [
        ("peligro", "mesa", None),
        ("precaucion", None, None),
    ]
    assert consulta(motor, "SELECT metodo, veredicto, duracion_ms FROM panel.verificaciones") == [
        ("tamano", "rechazado", None)
    ]
    assert consulta(motor, "SELECT count(*) FROM panel.detecciones") == [(4,)]


def test_una_clave_con_otro_tipo_se_lee_como_nula_y_no_rompe_la_vista(api, motor):
    """La API admite cualquier clave con un número, un booleano o un código: si la app envía
    «p95_ms»: "alto" o «etapa»: 3, el panel debe mostrar un hueco, no un error."""
    movil = portador(registrar(api))
    raros = [
        {"tipo": "latencia", "t_ms": 1, "datos": {"etapa": 3, "p95_ms": "alto", "n": True}},
        {"tipo": "aviso", "t_ms": 2, "datos": {"nivel": 1, "distancia_m": "cerca"}},
        {"tipo": "deteccion", "t_ms": 3, "datos": {"hito": False, "confianza": "alta"}},
        {"tipo": "verificacion", "t_ms": 4, "datos": {}},
    ]
    sesion = {
        "id": str(uuid.uuid4()),
        "inicio": datetime.now(UTC).isoformat(),
        "origen_vector": "codificador",
        "resultado": "tiempo",
        "duracion_ms": 60000,
        "eventos": raros,
    }
    assert api.post(LOTES, json={"sesiones": [sesion]}, headers=movil).status_code == 200

    assert consulta(motor, "SELECT etapa, p95_ms, fotogramas FROM panel.latencias") == [
        (None, None, None)
    ]
    assert consulta(motor, "SELECT nivel, distancia_m FROM panel.avisos") == [(None, None)]
    assert consulta(motor, "SELECT hito, confianza FROM panel.detecciones") == [(None, None)]
    assert consulta(motor, "SELECT metodo FROM panel.verificaciones") == [(None,)]
    assert consulta(motor, "SELECT localizado_ms, avisos, avisos_peligro FROM panel.busquedas") == [
        (None, 1, 0)
    ]


# ------------------------------------------------------------ usuario de solo lectura


def test_el_usuario_de_grafana_solo_lee_las_vistas(motor_lector, con_ejemplo):
    with motor_lector.connect() as conexion:
        assert conexion.execute(text("SELECT count(*) FROM panel.busquedas")).scalar_one() == 60
        # search_path = panel: también sin el nombre del esquema.
        assert conexion.execute(text("SELECT count(*) FROM latencias")).scalar_one() == 360
    prohibido = [
        "SELECT * FROM public.cuenta",
        "SELECT hash_token FROM public.dispositivo",
        "SELECT * FROM public.token_refresco",
        "SELECT * FROM public.objeto_personal",
        "SELECT * FROM public.sesion_busqueda",
        "SELECT * FROM public.evento",
        "DELETE FROM panel.busquedas",
        "CREATE TABLE panel.copia AS SELECT 1",
        "CREATE TEMP TABLE copia AS SELECT 1",
        "SET ROLE postgres",
    ]
    for orden in prohibido:
        with motor_lector.connect() as conexion, pytest.raises(DBAPIError):
            conexion.execute(text(orden))


def test_el_usuario_de_grafana_tiene_tiempo_y_conexiones_limitados(motor, motor_lector):
    with motor_lector.connect() as conexion:
        assert conexion.execute(text("SHOW statement_timeout")).scalar_one() == "15s"
        assert conexion.execute(text("SHOW default_transaction_read_only")).scalar_one() == "on"
    usuario = motor_lector.url.username
    fila = consulta(
        motor,
        "SELECT rolsuper, rolcreatedb, rolcreaterole, rolconnlimit FROM pg_roles "
        "WHERE rolname = :u",
        u=usuario,
    )
    assert fila == [(False, False, False, lector.CONEXIONES_MAXIMAS)]


def test_repetir_la_creacion_del_usuario_cambia_la_clave(motor, motor_lector):
    usuario = motor_lector.url.username
    lector.crear(motor, usuario, "otra-clave-de-pruebas-9876543210")
    nueva = create_engine(
        motor.url.set(username=usuario, password="otra-clave-de-pruebas-9876543210")
    )
    with nueva.connect() as conexion:
        assert conexion.execute(text("SELECT 1")).scalar_one() == 1
    nueva.dispose()
    lector.crear(motor, usuario, motor_lector.url.password)  # como estaba, para las demás pruebas


@pytest.mark.parametrize(
    ("usuario", "clave"),
    [
        ('lector"; DROP TABLE cuenta; --', "clave-de-pruebas-0123456789"),
        ("Lector", "clave-de-pruebas-0123456789"),
        ("", "clave-de-pruebas-0123456789"),
        ("panel_lectura", "clave-de-pruebas-0123456789"),
        ("lector_corto", "corta"),
    ],
)
def test_usuario_o_clave_no_validos(motor, usuario, clave):
    with pytest.raises(ValueError):
        lector.crear(motor, usuario, clave)
    if usuario != lector.ROL_PANEL:
        assert consulta(motor, "SELECT count(*) FROM pg_roles WHERE rolname = :u", u=usuario) == [
            (0,)
        ]


def test_no_se_degrada_a_un_superusuario(motor):
    superusuario = make_url(str(motor.url)).username
    if not consulta(motor, "SELECT rolsuper FROM pg_roles WHERE rolname = :u", u=superusuario)[0][
        0
    ]:
        pytest.skip("las pruebas no se ejecutan con un superusuario")
    with pytest.raises(ValueError):
        lector.crear(motor, superusuario, "clave-de-pruebas-0123456789")


# ------------------------------------------------------------------- datos de ejemplo


def test_los_datos_de_ejemplo_se_cargan_y_se_borran_enteros(motor):
    assert not ejemplo.hay_datos_de_ejemplo(motor)
    assert ejemplo.cargar(motor, busquedas=25, semilla=3) == 25
    assert ejemplo.hay_datos_de_ejemplo(motor)
    assert ejemplo.cargar(motor, busquedas=25, semilla=3) == 25  # sustituye, no acumula
    assert consulta(motor, "SELECT count(*), count(DISTINCT modelo) FROM panel.busquedas") == [
        (25, 1)
    ]
    assert consulta(motor, "SELECT DISTINCT modelo FROM dispositivo") == [(ejemplo.MODELO,)]
    # Todas las claves que usa el ejemplo las entiende alguna vista: ninguna columna queda vacía.
    for vista, columnas in {
        "latencias": "etapa, fotogramas, media_ms, p50_ms, p95_ms, max_ms",
        "detecciones": "hito",
        "avisos": "nivel, clase",
        "verificaciones": "metodo, veredicto",
    }.items():
        for columna in columnas.split(", "):
            sql = f"SELECT count(*), count({columna}) FROM panel.{vista}"
            total, con_valor = consulta(motor, sql)[0]
            assert total > 0 and con_valor == total, f"{vista}.{columna}"

    ejemplo.borrar(motor)
    assert consulta(
        motor,
        "SELECT (SELECT count(*) FROM dispositivo), (SELECT count(*) FROM sesion_busqueda), "
        "(SELECT count(*) FROM evento), (SELECT count(*) FROM escenario)",
    ) == [(0, 0, 0, 0)]


def test_borrar_el_ejemplo_no_toca_los_datos_reales(api, motor):
    movil = portador(registrar(api))
    escenarios.crear(motor, "Ejemplar de prueba")  # no empieza por el prefijo exacto
    real = {
        "id": str(uuid.uuid4()),
        "inicio": datetime.now(UTC).isoformat(),
        "origen_vector": "diccionario",
        "resultado": "encontrado",
        "duracion_ms": 1000,
    }
    assert api.post(LOTES, json={"sesiones": [real]}, headers=movil).status_code == 200
    ejemplo.cargar(motor, busquedas=5)
    ejemplo.borrar(motor)
    assert consulta(motor, "SELECT id::text, modelo FROM panel.busquedas") == [
        (real["id"], "iPhone15,3")
    ]
    assert consulta(motor, "SELECT nombre FROM escenario") == [("Ejemplar de prueba",)]


# ------------------------------------------------------------ paneles y aprovisionamiento


def test_los_json_versionados_son_los_que_genera_el_modulo():
    """Si falla: ejecutar «uv run python -m plataforma.paneles» y versionar el resultado."""
    en_disco = {f.name: f.read_text(encoding="utf-8") for f in (GRAFANA / "paneles").glob("*.json")}
    assert en_disco == paneles.generar()


def test_estructura_de_los_paneles():
    fuente = (GRAFANA / "provisioning" / "datasources" / "metricas.yml").read_text(encoding="utf-8")
    assert re.search(rf"^\s*uid: {paneles.FUENTE['uid']}\b", fuente, re.MULTILINE)
    assert re.search(rf"^\s*type: {paneles.FUENTE['type']}$", fuente, re.MULTILINE)
    assert "editable: false" in fuente
    proveedor = (GRAFANA / "provisioning" / "dashboards" / "paneles.yml").read_text(
        encoding="utf-8"
    )
    assert "allowUiUpdates: false" in proveedor and "disableDeletion: true" in proveedor

    uids = [t["uid"] for t in TABLEROS.values()]
    assert len(set(uids)) == len(uids) == 3
    for tablero in TABLEROS.values():
        assert tablero["editable"] is False and tablero["title"]
        ids = [p["id"] for p in tablero["panels"]]
        assert len(set(ids)) == len(ids)
        ocupadas = set()
        for panel in tablero["panels"]:
            assert panel["title"] and panel["datasource"] == paneles.FUENTE
            assert panel["targets"][0]["datasource"] == paneles.FUENTE
            pos = panel["gridPos"]
            assert pos["x"] + pos["w"] <= 24
            celdas = {
                (x, y)
                for x in range(pos["x"], pos["x"] + pos["w"])
                for y in range(pos["y"], pos["y"] + pos["h"])
            }
            assert not celdas & ocupadas, f"«{panel['title']}» se solapa con otro panel"
            ocupadas |= celdas
        for variable in tablero["templating"]["list"]:
            if variable["multi"]:
                assert variable["includeAll"] and variable["allValue"] == paneles.TODOS
    # El enlace de «Últimas búsquedas» apunta al panel de detalle y a su variable.
    enlaces = json.dumps(TABLEROS["resultados.json"])
    assert f"/d/{TABLEROS['busqueda.json']['uid']}/?var-busqueda=" in enlaces


@pytest.mark.parametrize("sql", CONSULTAS)
def test_las_consultas_solo_leen_las_vistas_del_panel(sql):
    origenes = re.findall(r"\b(?:FROM|JOIN)\s+([a-z_.]+)", sql)
    assert origenes and all(o.removeprefix("panel.") in VISTAS for o in origenes), origenes
    assert all(o.startswith("panel.") for o in origenes), origenes
    assert not re.search(r"\b(INSERT|UPDATE|DELETE|DROP|ALTER|GRANT|COPY)\b", sql, re.IGNORECASE)


@pytest.mark.parametrize("sql", CONSULTAS)
def test_cada_consulta_funciona_con_la_base_de_datos_vacia(motor_lector, sql):
    with motor_lector.connect() as conexion:
        conexion.execute(text(sql_de_grafana(sql))).all()


@pytest.mark.parametrize("sql", CONSULTAS)
def test_cada_consulta_devuelve_datos_con_el_ejemplo(motor, motor_lector, con_ejemplo, sql):
    una = str(consulta(motor, "SELECT id FROM panel.busquedas WHERE avisos > 0 LIMIT 1")[0][0])
    filtros = [
        {},  # «Todos» en las tres variables
        {"modelo": f"'{ejemplo.MODELO}'", "version": "'0.1 (ejemplo)','0.2 (ejemplo)'"},
    ]
    for variables in filtros:
        with motor_lector.connect() as conexion:
            filas = conexion.execute(text(sql_de_grafana(sql, una, **variables))).all()
        assert filas, "el panel se quedaría vacío"
        # Una cifra (una fila y una columna) no puede quedar sin valor con datos de ejemplo.
        if len(filas) == 1 and len(filas[0]) == 1:
            assert filas[0][0] is not None
    # Un filtro que no deja nada no debe dar error (división entre cero, percentil sin filas…).
    with motor_lector.connect() as conexion:
        conexion.execute(text(sql_de_grafana(sql, escenario="'no existe'"))).all()


def test_las_cifras_del_panel_coinciden_con_los_datos(motor, motor_lector, con_ejemplo):
    """La tasa de éxito y la mediana del panel, recalculadas a mano desde las tablas."""
    filas = consulta(motor, "SELECT resultado, duracion_ms FROM sesion_busqueda")
    encontradas = sorted(d for r, d in filas if r == "encontrado")
    mitad = len(encontradas) // 2
    mediana = (
        encontradas[mitad]
        if len(encontradas) % 2
        else (encontradas[mitad - 1] + encontradas[mitad]) / 2
    )
    cifras = {p["title"]: p["targets"][0]["rawSql"] for p in TABLEROS["resultados.json"]["panels"]}
    with motor_lector.connect() as conexion:

        def valor(titulo):
            return conexion.execute(text(sql_de_grafana(cifras[titulo]))).scalar_one()

        assert valor("Búsquedas") == len(filas) == 60
        assert valor("Tasa de éxito") == pytest.approx(len(encontradas) / len(filas))
        assert valor("Mediana hasta encontrarlo") == pytest.approx(mediana / 1000)
