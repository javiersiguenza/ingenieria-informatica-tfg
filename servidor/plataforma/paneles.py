# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Paneles de Grafana del supervisor de las pruebas (S04, RF-11), definidos como código.

Este módulo es la fuente única: «python -m plataforma.paneles» escribe los JSON de
servidor/grafana/paneles/, que Grafana carga al arrancar (aprovisionamiento por ficheros). Una
prueba comprueba que los JSON versionados son los que genera este módulo, y otra ejecuta cada
consulta con el usuario de solo lectura.

Cuatro paneles:
- resultados:     tasa de éxito y tiempos por escenario, objeto y origen de la consulta; avisos.
- rendimiento:    latencia por etapa frente al límite de 200 ms (RNF-03) y fotogramas por segundo.
- busqueda:       ficha y línea de tiempo de una búsqueda concreta.
- administracion: estado de la plataforma: cuentas y sesiones abiertas, instalaciones, llegada
                  de los lotes, progreso de la evaluación (V05) y espacio en disco.

Todas las consultas leen las vistas del esquema «panel» (migraciones 0002 y 0004). Las de los tres
primeros filtran por el intervalo de tiempo del panel y por las variables Escenario, Modelo y
Versión; las de administración no tienen variables (es el estado actual de la plataforma).
"""

import json
import sys
from pathlib import Path

DESTINO = Path(__file__).resolve().parent.parent / "grafana" / "paneles"
# Debe coincidir con grafana/provisioning/datasources/metricas.yml.
FUENTE = {"type": "grafana-postgresql-datasource", "uid": "tfg-metricas"}
LIMITE_MS = 200  # RNF-03: del fotograma a la señal, percentil 95
OBJETIVO_V05 = 60  # OE9: búsquedas con los ojos vendados en los escenarios de la evaluación
MINUTOS_ACCESO = 15  # vida del token de acceso (S02): refresco más reciente = sesión en uso
ETAPA_TOTAL = "total"
# Valor de «Todos» en las variables: así una variable sin opciones (base de datos vacía) no deja
# un «IN ()» que rompa la consulta.
TODOS = "'__todos__'"

# Filtro común. Sirve para todas las vistas: todas tienen estas cuatro columnas.
FILTRO = (
    "$__timeFilter(inicio)"
    f" AND ({TODOS} IN ($escenario) OR escenario IN ($escenario))"
    f" AND ({TODOS} IN ($modelo) OR modelo IN ($modelo))"
    f" AND ({TODOS} IN ($version) OR version_app IN ($version))"
)
MEDIANA = "percentile_cont(0.5) WITHIN GROUP (ORDER BY {})"
P90 = "percentile_cont(0.9) WITHIN GROUP (ORDER BY {})"
TASA = "(count(*) FILTER (WHERE resultado = 'encontrado'))::float8 / nullif(count(*), 0)"
# Columnas de resumen que comparten las tablas por escenario, por objeto y por origen.
RESUMEN = f"""count(*) AS "Búsquedas",
       count(*) FILTER (WHERE resultado = 'encontrado') AS "Encontradas",
       {TASA} AS "Tasa de éxito",
       {MEDIANA.format("duracion_ms")} FILTER (WHERE resultado = 'encontrado') / 1000.0
           AS "Encontrarlo (mediana)",
       {P90.format("duracion_ms")} FILTER (WHERE resultado = 'encontrado') / 1000.0
           AS "Encontrarlo (percentil 90)",
       {MEDIANA.format("localizado_ms")} / 1000.0 AS "Localizarlo (mediana)\""""
# Unidades con sufijo fijo: «s» y «ms» de Grafana cambian solos a minutos o segundos y las
# columnas dejarían de poder compararse de un vistazo.
SEGUNDOS, MILISEGUNDOS, METROS = "suffix: s", "suffix: ms", "suffix: m"
UNIDADES_RESUMEN = {
    "Tasa de éxito": "percentunit",
    "Encontrarlo (mediana)": SEGUNDOS,
    "Encontrarlo (percentil 90)": SEGUNDOS,
    "Localizarlo (mediana)": SEGUNDOS,
}


# --------------------------------------------------------------------------- piezas


def _variable(nombre: str, etiqueta: str, columna: str) -> dict:
    consulta = f"SELECT DISTINCT {columna} FROM panel.busquedas ORDER BY 1"
    return {
        "name": nombre,
        "label": etiqueta,
        "type": "query",
        "datasource": FUENTE,
        "query": consulta,
        "definition": consulta,
        "refresh": 2,  # al cambiar el intervalo de tiempo (y al abrir el panel)
        "multi": True,
        "includeAll": True,
        "allValue": TODOS,
        "current": {"selected": True, "text": ["All"], "value": ["$__all"]},
        "sort": 1,
    }


VARIABLES = [
    _variable("escenario", "Escenario", "escenario"),
    _variable("modelo", "Modelo", "modelo"),
    _variable("version", "Versión", "version_app"),
]


def _panel(
    tipo: str,
    titulo: str,
    sql: str,
    pos: tuple[int, int, int, int],
    *,
    ayuda: str = "",
    unidad: str | None = None,
    decimales: int | None = None,
    unidades: dict[str, str] | None = None,
    umbral: float | None = None,
    opciones: dict | None = None,
    estilo: dict | None = None,
    sobrescrituras: list[dict] | None = None,
) -> dict:
    """Un panel con una sola consulta SQL. «pos» es (x, y, ancho, alto) en la rejilla de 24."""
    x, y, ancho, alto = pos
    defecto: dict = {"custom": estilo or {}}
    if unidad:
        defecto["unit"] = unidad
    if decimales is not None:
        defecto["decimals"] = decimales
    if umbral is None:
        defecto["color"] = (
            {"mode": "fixed", "fixedColor": "text"}
            if tipo == "stat"
            else {"mode": "palette-classic"}
        )
    else:
        defecto["color"] = {"mode": "thresholds"}
        defecto["thresholds"] = {
            "mode": "absolute",
            "steps": [{"color": "green", "value": None}, {"color": "red", "value": umbral}],
        }
    porColumna = [
        {
            "matcher": {"id": "byName", "options": columna},
            "properties": [{"id": "unit", "value": u}, {"id": "decimals", "value": 1}],
        }
        for columna, u in (unidades or {}).items()
    ]
    return {
        "type": tipo,
        "title": titulo,
        "description": ayuda,
        "gridPos": {"x": x, "y": y, "w": ancho, "h": alto},
        "datasource": FUENTE,
        "targets": [
            {
                "refId": "A",
                "datasource": FUENTE,
                "format": "table",
                "rawQuery": True,
                "editorMode": "code",
                "rawSql": sql.strip(),
            }
        ],
        "fieldConfig": {"defaults": defecto, "overrides": porColumna + (sobrescrituras or [])},
        "options": opciones or {},
    }


def _cifra(titulo: str, sql: str, pos, **kw) -> dict:
    opciones = {
        "reduceOptions": {"calcs": ["lastNotNull"], "fields": "", "values": False},
        "colorMode": "value",
        "graphMode": "none",
        "textMode": "value",
    }
    return _panel("stat", titulo, sql, pos, opciones=opciones, **kw)


def _tabla(titulo: str, sql: str, pos, *, ancha: str | None = None, **kw) -> dict:
    """«ancha» es la columna de texto que no debe quedar cortada (nombre del escenario…)."""
    opciones = {"cellHeight": "sm", "showHeader": True}
    if ancha:
        minimo = {
            "matcher": {"id": "byName", "options": ancha},
            "properties": [{"id": "custom.minWidth", "value": 230}],
        }
        kw["sobrescrituras"] = [minimo, *kw.get("sobrescrituras", [])]
    return _panel("table", titulo, sql, pos, opciones=opciones, **kw)


def _serie(titulo: str, sql: str, pos, *, puntos: bool = False, **kw) -> dict:
    estilo = (
        {"drawStyle": "points", "pointSize": 7}
        if puntos
        else {"drawStyle": "bars", "fillOpacity": 60, "lineWidth": 1}
    )
    if kw.get("umbral") is not None:
        # Línea discontinua en el límite y puntos del color de su tramo.
        estilo |= {"thresholdsStyle": {"mode": "dashed"}, "gradientMode": "scheme"}
    opciones = {
        "legend": {"displayMode": "list", "placement": "bottom", "showLegend": True},
        "tooltip": {"mode": "multi", "sort": "none"},
    }
    return _panel("timeseries", titulo, sql, pos, opciones=opciones, estilo=estilo, **kw)


def _color(columna: str, color: str) -> dict:
    return {
        "matcher": {"id": "byName", "options": columna},
        "properties": [{"id": "color", "value": {"mode": "fixed", "fixedColor": color}}],
    }


def _tablero(uid: str, titulo: str, descripcion: str, paneles: list[dict], variables=None) -> dict:
    for i, panel in enumerate(paneles, start=1):
        panel["id"] = i
    return {
        "uid": uid,
        "title": titulo,
        "description": descripcion,
        "tags": ["tfg"],
        "timezone": "browser",
        "editable": False,
        "graphTooltip": 0,
        "schemaVersion": 39,
        "version": 1,
        "time": {"from": "now-90d", "to": "now"},
        "refresh": "",
        "annotations": {"list": []},
        "links": [
            {
                "type": "dashboards",
                "title": "Paneles del TFG",
                "tags": ["tfg"],
                "asDropdown": False,
                "includeVars": True,
                "keepTime": True,
            }
        ],
        "templating": {"list": VARIABLES if variables is None else variables},
        "panels": paneles,
    }


# ------------------------------------------------------------------------ resultados


def resultados() -> dict:
    b = f"FROM panel.busquedas WHERE {FILTRO}"
    paneles = [
        _cifra("Búsquedas", f"SELECT count(*) {b}", (0, 0, 4, 4)),
        _cifra(
            "Tasa de éxito",
            f"SELECT {TASA} {b}",
            (4, 0, 5, 4),
            unidad="percentunit",
            decimales=1,
            ayuda="Búsquedas que terminan en «encontrado» entre todas las del filtro.",
        ),
        _cifra(
            "Mediana hasta encontrarlo",
            f"SELECT {MEDIANA.format('duracion_ms')} / 1000.0 {b} AND resultado = 'encontrado'",
            (9, 0, 5, 4),
            unidad=SEGUNDOS,
            decimales=1,
            ayuda="Duración de las búsquedas que terminan en «encontrado».",
        ),
        _cifra(
            "Mediana hasta localizarlo",
            f"SELECT {MEDIANA.format('localizado_ms')} / 1000.0 {b}",
            (14, 0, 5, 4),
            unidad=SEGUNDOS,
            decimales=1,
            ayuda="Tiempo desde el inicio hasta la primera detección confirmada del objeto.",
        ),
        _cifra(
            "Con aviso de peligro",
            f"SELECT (count(*) FILTER (WHERE avisos_peligro > 0))::float8 / nullif(count(*), 0)"
            f" {b}",
            (19, 0, 5, 4),
            unidad="percentunit",
            decimales=1,
            ayuda="Búsquedas en las que hubo al menos un aviso de obstáculo de nivel peligro.",
        ),
        _tabla(
            "Resultados por escenario",
            f"""
SELECT escenario AS "Escenario",
       {RESUMEN},
       round(avg(avisos_peligro), 2) AS "Avisos de peligro (media)",
       round(avg(perdidas), 2) AS "Pérdidas del objeto (media)"
{b}
GROUP BY escenario ORDER BY escenario""",
            (0, 4, 24, 8),
            ancha="Escenario",
            unidades=UNIDADES_RESUMEN,
            ayuda="Los tiempos hasta encontrarlo solo cuentan las búsquedas con éxito.",
        ),
        _panel(
            "barchart",
            "Resultado de las búsquedas por escenario",
            f"""
SELECT escenario AS "Escenario",
       count(*) FILTER (WHERE resultado = 'encontrado') AS "Encontrado",
       count(*) FILTER (WHERE resultado = 'cancelado') AS "Cancelado",
       count(*) FILTER (WHERE resultado = 'tiempo') AS "Tiempo agotado"
{b}
GROUP BY escenario ORDER BY escenario""",
            (0, 12, 12, 9),
            opciones={
                "xField": "Escenario",
                "orientation": "horizontal",
                "stacking": "normal",
                "showValue": "auto",
                "legend": {"displayMode": "list", "placement": "bottom", "showLegend": True},
                "tooltip": {"mode": "multi", "sort": "none"},
            },
            estilo={"fillOpacity": 80},
            sobrescrituras=[
                _color("Encontrado", "green"),
                _color("Cancelado", "orange"),
                _color("Tiempo agotado", "red"),
            ],
        ),
        _serie(
            "Búsquedas por día",
            f"""
SELECT $__timeGroup(inicio, '1d') AS time,
       count(*) AS "Búsquedas",
       count(*) FILTER (WHERE resultado = 'encontrado') AS "Encontradas"
{b}
GROUP BY 1 ORDER BY 1""",
            (12, 12, 12, 9),
        ),
        _tabla(
            "Por objeto buscado",
            f"""
SELECT coalesce(objeto_en, '(fuera del diccionario)') AS "Objeto",
       {RESUMEN}
{b}
GROUP BY 1 ORDER BY 2 DESC, 1""",
            (0, 21, 24, 8),
            ancha="Objeto",
            unidades=UNIDADES_RESUMEN,
            ayuda="Lo buscado solo llega al servidor si es una entrada del diccionario; el resto "
            "se agrupa sin nombre.",
        ),
        _tabla(
            "Por origen de la consulta",
            f"""
SELECT origen_vector AS "Origen",
       {RESUMEN}
{b}
GROUP BY 1 ORDER BY 1""",
            (0, 29, 24, 6),
            unidades=UNIDADES_RESUMEN,
            ayuda="diccionario = vector precalculado; codificador = objeto fuera del diccionario "
            "o con atributos; personal = vocabulario personal.",
        ),
        _tabla(
            "Avisos de obstáculos",
            f"""
SELECT coalesce(nivel, '(sin nivel)') AS "Nivel",
       coalesce(clase, '(sin clase)') AS "Clase",
       count(*) AS "Avisos",
       count(DISTINCT sesion_id) AS "Búsquedas afectadas",
       {MEDIANA.format("distancia_m")} AS "Distancia mediana"
FROM panel.avisos WHERE {FILTRO}
GROUP BY 1, 2 ORDER BY 3 DESC, 1, 2""",
            (0, 35, 12, 8),
            unidades={"Distancia mediana": METROS},
        ),
        _tabla(
            "Verificaciones de las detecciones",
            f"""
SELECT coalesce(metodo, '(sin método)') AS "Método",
       coalesce(veredicto, '(sin veredicto)') AS "Veredicto",
       count(*) AS "Verificaciones",
       count(DISTINCT sesion_id) AS "Búsquedas",
       {MEDIANA.format("duracion_ms")} AS "Duración mediana"
FROM panel.verificaciones WHERE {FILTRO}
GROUP BY 1, 2 ORDER BY 1, 2""",
            (12, 35, 12, 8),
            unidades={"Duración mediana": MILISEGUNDOS},
            ayuda="tamano = filtro de plausibilidad física con LiDAR (RF-16); vlm = ruta lenta.",
        ),
        _tabla(
            "Últimas búsquedas",
            f"""
SELECT inicio AS "Inicio", id::text AS "Búsqueda", escenario AS "Escenario",
       coalesce(objeto_en, '(fuera del diccionario)') AS "Objeto", resultado AS "Resultado",
       duracion_ms / 1000.0 AS "Duración", localizado_ms / 1000.0 AS "Hasta localizarlo",
       avisos AS "Avisos", fps_medio AS "Fotogramas por segundo",
       modelo AS "Modelo", version_app AS "Versión"
{b}
ORDER BY inicio DESC LIMIT 200""",
            (0, 43, 24, 10),
            ancha="Escenario",
            unidades={"Duración": SEGUNDOS, "Hasta localizarlo": SEGUNDOS},
            sobrescrituras=[
                {
                    "matcher": {"id": "byName", "options": "Búsqueda"},
                    "properties": [
                        {
                            "id": "links",
                            "value": [
                                {
                                    "title": "Ver el detalle de esta búsqueda",
                                    "url": "/d/tfg-busqueda/?var-busqueda=${__value.raw}"
                                    "&${__url_time_range}",
                                }
                            ],
                        }
                    ],
                }
            ],
            ayuda="Las 200 más recientes. El identificador abre el detalle de la búsqueda.",
        ),
    ]
    return _tablero(
        "tfg-resultados",
        "Resultados de las búsquedas",
        "Tasa de éxito y tiempos por escenario a partir de las métricas que envía la app (RF-11).",
        paneles,
    )


# ----------------------------------------------------------------------- rendimiento


def rendimiento() -> dict:
    total = f"FROM panel.latencias WHERE etapa = '{ETAPA_TOTAL}' AND {FILTRO}"
    ms = {"unidad": MILISEGUNDOS, "decimales": 1}
    paneles = [
        _cifra(
            "Peor percentil 95 de una búsqueda",
            f"SELECT max(p95_ms) {total}",
            (0, 0, 6, 4),
            umbral=LIMITE_MS,
            ayuda=f"Del fotograma a la señal (etapa «{ETAPA_TOTAL}»). Límite de RNF-03: "
            f"{LIMITE_MS} ms.",
            **ms,
        ),
        _cifra(
            "Mediana de los percentiles 95",
            f"SELECT {MEDIANA.format('p95_ms')} {total}",
            (6, 0, 5, 4),
            umbral=LIMITE_MS,
            ayuda="Cada búsqueda envía su percentil 95; esta es la mediana entre búsquedas.",
            **ms,
        ),
        _cifra(
            f"Búsquedas por encima de {LIMITE_MS} ms",
            f"SELECT count(*) FILTER (WHERE p95_ms > {LIMITE_MS}) {total}",
            (11, 0, 5, 4),
            umbral=1,
        ),
        _cifra(
            "Búsquedas con latencias",
            f"SELECT count(DISTINCT sesion_id) {total}",
            (16, 0, 4, 4),
        ),
        _cifra(
            "Fotogramas por segundo",
            f"SELECT avg(fps_medio) FROM panel.busquedas WHERE {FILTRO}",
            (20, 0, 4, 4),
            decimales=1,
            ayuda="Media del ritmo de análisis de las búsquedas del filtro.",
        ),
        _tabla(
            "Latencia por etapa",
            f"""
SELECT coalesce(etapa, '(sin etapa)') AS "Etapa",
       count(*) AS "Búsquedas",
       sum(fotogramas)::bigint AS "Fotogramas",
       sum(media_ms * fotogramas) / nullif(sum(fotogramas) FILTER (WHERE media_ms IS NOT NULL), 0)
           AS "Media",
       {MEDIANA.format("p50_ms")} AS "Mediana de las medianas",
       {MEDIANA.format("p95_ms")} AS "Mediana de los percentiles 95",
       max(p95_ms) AS "Peor percentil 95",
       max(max_ms) AS "Máximo"
FROM panel.latencias WHERE {FILTRO}
GROUP BY 1 ORDER BY 6 DESC NULLS LAST""",
            (0, 4, 14, 9),
            unidades={
                "Media": MILISEGUNDOS,
                "Mediana de las medianas": MILISEGUNDOS,
                "Mediana de los percentiles 95": MILISEGUNDOS,
                "Peor percentil 95": MILISEGUNDOS,
                "Máximo": MILISEGUNDOS,
            },
            ayuda="La app envía un resumen por búsqueda y etapa, no un dato por fotograma: los "
            "percentiles se resumen entre búsquedas y la media se pondera por fotogramas.",
        ),
        _panel(
            "bargauge",
            "Percentil 95 mediano por etapa",
            f"""
SELECT coalesce(etapa, '(sin etapa)') AS "Etapa", {MEDIANA.format("p95_ms")} AS "p95"
FROM panel.latencias WHERE {FILTRO}
GROUP BY 1 ORDER BY 2 DESC NULLS LAST""",
            (14, 4, 10, 9),
            umbral=LIMITE_MS,
            opciones={
                "reduceOptions": {"calcs": ["lastNotNull"], "fields": "/^p95$/", "values": True},
                "orientation": "horizontal",
                "displayMode": "basic",
                "valueMode": "color",
                "showUnfilled": True,
            },
            **ms,
        ),
        _serie(
            "Percentil 95 de cada búsqueda (fotograma a señal)",
            f'SELECT inicio AS time, p95_ms AS "Percentil 95" {total} ORDER BY 1',
            (0, 13, 12, 9),
            puntos=True,
            umbral=LIMITE_MS,
            **ms,
        ),
        _serie(
            "Fotogramas por segundo de cada búsqueda",
            f"""
SELECT inicio AS time, fps_medio AS "Fotogramas por segundo"
FROM panel.busquedas WHERE fps_medio IS NOT NULL AND {FILTRO} ORDER BY 1""",
            (12, 13, 12, 9),
            puntos=True,
            decimales=1,
        ),
        _tabla(
            "Por modelo de dispositivo y versión de la app",
            f"""
SELECT b.modelo AS "Modelo", b.version_app AS "Versión",
       count(*) AS "Búsquedas",
       avg(b.fps_medio) AS "Fotogramas por segundo",
       {MEDIANA.format("l.p50_ms")} AS "Mediana de las medianas",
       {MEDIANA.format("l.p95_ms")} AS "Mediana de los percentiles 95",
       max(l.p95_ms) AS "Peor percentil 95"
FROM (SELECT * FROM panel.busquedas WHERE {FILTRO}) b
LEFT JOIN panel.latencias l ON l.sesion_id = b.id AND l.etapa = '{ETAPA_TOTAL}'
GROUP BY 1, 2 ORDER BY 1, 2""",
            (0, 22, 24, 7),
            unidades={
                "Mediana de las medianas": MILISEGUNDOS,
                "Mediana de los percentiles 95": MILISEGUNDOS,
                "Peor percentil 95": MILISEGUNDOS,
            },
            ayuda=f"Latencias de la etapa «{ETAPA_TOTAL}» (del fotograma a la señal).",
        ),
    ]
    return _tablero(
        "tfg-rendimiento",
        "Rendimiento en el dispositivo",
        f"Latencia por etapa frente al límite de {LIMITE_MS} ms (RNF-03) y ritmo de análisis.",
        paneles,
    )


# -------------------------------------------------------------------------- búsqueda


def busqueda() -> dict:
    consulta = (
        f"SELECT id::text FROM (SELECT id, inicio FROM panel.busquedas WHERE {FILTRO} "
        "ORDER BY inicio DESC LIMIT 200) recientes"
    )
    variable = {
        "name": "busqueda",
        "label": "Búsqueda",
        "type": "query",
        "datasource": FUENTE,
        "query": consulta,
        "definition": consulta,
        "refresh": 2,
        "multi": False,
        "includeAll": False,
        "sort": 0,
    }
    # Variable de un solo valor: Grafana la inserta sin comillas, así que las pone la consulta.
    esta = "sesion_id::text = '$busqueda'"
    paneles = [
        _tabla(
            "Ficha",
            """
SELECT inicio AS "Inicio", escenario AS "Escenario",
       coalesce(objeto_en, '(fuera del diccionario)') AS "Objeto", origen_vector AS "Origen",
       resultado AS "Resultado", duracion_ms / 1000.0 AS "Duración",
       localizado_ms / 1000.0 AS "Hasta localizarlo", avisos AS "Avisos",
       avisos_peligro AS "Avisos de peligro", perdidas AS "Pérdidas del objeto",
       fps_medio AS "Fotogramas por segundo", modelo AS "Modelo", version_app AS "Versión"
FROM panel.busquedas WHERE id::text = '$busqueda'""",
            (0, 0, 24, 4),
            unidades={"Duración": SEGUNDOS, "Hasta localizarlo": SEGUNDOS},
        ),
        _tabla(
            "Línea de tiempo",
            f"""
SELECT t_ms / 1000.0 AS "Segundo", 'detección' AS "Tipo", hito AS "Qué",
       confianza AS "Confianza", distancia_m AS "Distancia"
FROM panel.detecciones WHERE {esta}
UNION ALL
SELECT t_ms / 1000.0, 'aviso', concat_ws(' · ', nivel, clase), NULL, distancia_m
FROM panel.avisos WHERE {esta}
UNION ALL
SELECT t_ms / 1000.0, 'verificación', concat_ws(' · ', metodo, veredicto), NULL, NULL
FROM panel.verificaciones WHERE {esta}
ORDER BY 1""",
            (0, 4, 13, 12),
            unidades={"Segundo": SEGUNDOS, "Distancia": METROS},
            ayuda="Detecciones, avisos y verificaciones en el orden en que ocurrieron.",
        ),
        _tabla(
            "Latencia por etapa",
            f"""
SELECT coalesce(etapa, '(sin etapa)') AS "Etapa", fotogramas::bigint AS "Fotogramas",
       media_ms AS "Media", p50_ms AS "Mediana", p95_ms AS "Percentil 95", max_ms AS "Máximo"
FROM panel.latencias WHERE {esta}
ORDER BY p95_ms DESC NULLS LAST""",
            (13, 4, 11, 12),
            unidades={
                "Media": MILISEGUNDOS,
                "Mediana": MILISEGUNDOS,
                "Percentil 95": MILISEGUNDOS,
                "Máximo": MILISEGUNDOS,
            },
        ),
    ]
    return _tablero(
        "tfg-busqueda",
        "Detalle de una búsqueda",
        "Ficha, línea de tiempo y latencias de una búsqueda. Se llega desde «Últimas búsquedas».",
        paneles,
        variables=[*VARIABLES, variable],
    )


# ---------------------------------------------------------------------- administración


def _momento(funcion: str, columna: str, vista: str) -> str:
    """Momento más reciente (max) o más antiguo (min) de una columna, en milisegundos desde 1970,
    que es lo que espera la unidad «dateTimeFromNow» («hace 3 horas»)."""
    return f"SELECT 1000 * date_part('epoch', {funcion}({columna})) FROM panel.{vista}"


def _si_no(*columnas: str) -> list[dict]:
    """Muestra «sí» y «no» en vez de true y false."""
    textos = {"true": {"text": "sí", "index": 0}, "false": {"text": "no", "index": 1}}
    return [
        {
            "matcher": {"id": "byName", "options": columna},
            "properties": [{"id": "mappings", "value": [{"type": "value", "options": textos}]}],
        }
        for columna in columnas
    ]


def _medidor(titulo: str, sql: str, pos, *, objetivo: int, ayuda: str = "") -> dict:
    """Medidor de 0 al objetivo: naranja hasta alcanzarlo y verde a partir de ahí."""
    panel = _panel(
        "gauge",
        titulo,
        sql,
        pos,
        ayuda=ayuda,
        opciones={
            "reduceOptions": {"calcs": ["lastNotNull"], "fields": "", "values": False},
            "showThresholdMarkers": True,
            "showThresholdLabels": False,
        },
    )
    panel["fieldConfig"]["defaults"] |= {
        "min": 0,
        "max": objetivo,
        "color": {"mode": "thresholds"},
        "thresholds": {
            "mode": "absolute",
            "steps": [{"color": "orange", "value": None}, {"color": "green", "value": objetivo}],
        },
    }
    return panel


def administracion() -> dict:
    en_uso = f"ultima_actividad > now() - interval '{MINUTOS_ACCESO} minutes'"
    paneles = [
        # --- cuentas
        _cifra("Cuentas", "SELECT count(*) FROM panel.cuentas", (0, 0, 4, 4)),
        _cifra(
            "Sesiones abiertas",
            "SELECT count(*) FROM panel.sesiones_de_cuenta WHERE estado = 'abierta'",
            (4, 0, 4, 4),
            ayuda="Inicios de sesión con un token de refresco válido (ni cerrados ni caducados). "
            "Un mismo usuario puede tener una por teléfono.",
        ),
        _cifra(
            "En uso ahora",
            f"SELECT count(*) FROM panel.sesiones_de_cuenta WHERE estado = 'abierta' AND {en_uso}",
            (8, 0, 4, 4),
            ayuda=f"Sesiones que han refrescado el acceso en los últimos {MINUTOS_ACCESO} minutos: "
            "la app lo pide al usarla, así que están activas ahora o lo estuvieron hace muy poco.",
        ),
        _cifra(
            "Altas en 7 días",
            "SELECT count(*) FROM panel.cuentas WHERE creada > now() - interval '7 days'",
            (12, 0, 4, 4),
        ),
        _cifra(
            "Instalaciones",
            "SELECT count(*) FROM panel.instalaciones",
            (16, 0, 4, 4),
            ayuda="Instalaciones de la app con el envío de métricas activado alguna vez. No se "
            "pueden relacionar con las cuentas (AD-16).",
        ),
        _cifra(
            "Instalaciones activas en 7 días",
            "SELECT count(*) FROM panel.instalaciones "
            "WHERE ultima_recepcion > now() - interval '7 days'",
            (20, 0, 4, 4),
            ayuda="Instalaciones que han enviado alguna búsqueda en los últimos 7 días.",
        ),
        # --- métricas y evaluación
        _cifra("Búsquedas recibidas", "SELECT count(*) FROM panel.recepciones", (0, 4, 4, 4)),
        _cifra(
            "Eventos recibidos",
            "SELECT coalesce(sum(eventos), 0) FROM panel.recepciones",
            (4, 4, 4, 4),
        ),
        _cifra(
            "Último lote recibido",
            _momento("max", "recibida", "recepciones"),
            (8, 4, 4, 4),
            unidad="dateTimeFromNow",
            ayuda="Cuándo llegó la última búsqueda al servidor.",
        ),
        _medidor(
            f"Búsquedas de la evaluación (objetivo {OBJETIVO_V05})",
            "SELECT coalesce(sum(busquedas), 0) FROM panel.escenarios",
            (12, 4, 4, 4),
            objetivo=OBJETIVO_V05,
            ayuda=f"Búsquedas etiquetadas con un escenario. OE9 pide al menos {OBJETIVO_V05}.",
        ),
        _cifra(
            "Búsqueda más antigua guardada",
            _momento("min", "inicio", "recepciones"),
            (16, 4, 4, 4),
            unidad="dateTimeFromNow",
            ayuda="Las métricas se conservan hasta cerrar la evaluación y entonces se purgan "
            "(S09, purgar_metricas.sh).",
        ),
        _cifra(
            "Base de datos",
            "SELECT bytes FROM panel.almacenamiento WHERE tabla = '(base de datos completa)'",
            (20, 4, 4, 4),
            unidad="bytes",
            decimales=1,
            ayuda="Tamaño en disco de la base de datos completa (el VPS tiene 40 GB).",
        ),
        # --- evolución
        _serie(
            "Altas por día",
            """
SELECT $__timeGroup(creada, '1d') AS time, count(*) AS "Cuentas"
FROM panel.cuentas WHERE $__timeFilter(creada)
GROUP BY 1 ORDER BY 1""",
            (0, 8, 8, 8),
        ),
        _serie(
            "Inicios de sesión por día",
            """
SELECT $__timeGroup(inicio, '1d') AS time, count(*) AS "Inicios de sesión"
FROM panel.sesiones_de_cuenta WHERE $__timeFilter(inicio)
GROUP BY 1 ORDER BY 1""",
            (8, 8, 8, 8),
            ayuda="Cada inicio de sesión (o alta) en un teléfono abre una sesión nueva.",
        ),
        _serie(
            "Búsquedas recibidas por día",
            """
SELECT $__timeGroup(recibida, '1d') AS time, count(*) AS "Búsquedas",
       count(*) FILTER (WHERE escenario <> '(sin escenario)') AS "Con escenario"
FROM panel.recepciones WHERE $__timeFilter(recibida)
GROUP BY 1 ORDER BY 1""",
            (16, 8, 8, 8),
        ),
        # --- detalle
        _tabla(
            "Sesiones de cuenta",
            f"""
SELECT sesion AS "Sesión", cuenta AS "Cuenta", estado AS "Estado",
       (estado = 'abierta' AND {en_uso}) AS "En uso ahora",
       inicio AS "Inicio", ultima_actividad AS "Última actividad", caduca AS "Caduca",
       refrescos AS "Refrescos"
FROM panel.sesiones_de_cuenta
ORDER BY (estado = 'abierta') DESC, ultima_actividad DESC LIMIT 200""",
            (0, 16, 14, 9),
            sobrescrituras=[
                *_si_no("En uso ahora"),
                {
                    "matcher": {"id": "byName", "options": "Estado"},
                    "properties": [
                        {"id": "custom.cellOptions", "value": {"type": "color-text"}},
                        {
                            "id": "mappings",
                            "value": [
                                {
                                    "type": "value",
                                    "options": {
                                        "abierta": {"color": "green", "index": 0},
                                        "cerrada": {"color": "text", "index": 1},
                                        "caducada": {"color": "orange", "index": 2},
                                    },
                                }
                            ],
                        },
                    ],
                },
            ],
            ayuda="Una fila por inicio de sesión en un teléfono. «Cerrada» = el usuario salió o "
            "se revocó por reutilizar un token de refresco; «caducada» = 30 días sin usarla. "
            "Los tokens caducados se borran en el siguiente refresco de esa cuenta.",
        ),
        _tabla(
            "Detalle de las cuentas",
            """
SELECT cuenta AS "Cuenta", creada AS "Alta", sesiones_abiertas AS "Sesiones abiertas",
       ultima_actividad AS "Última actividad", con_preferencias AS "Preferencias",
       objetos_personales AS "Objetos personales"
FROM panel.cuentas
ORDER BY ultima_actividad DESC NULLS LAST, creada DESC LIMIT 200""",
            (14, 16, 10, 9),
            sobrescrituras=_si_no("Preferencias"),
            ayuda="Sin emails ni contenido: la cuenta se identifica con el principio de su id. "
            "Para localizar una cuenta concreta hay que consultar la base de datos en el VPS.",
        ),
        _tabla(
            "Detalle de las instalaciones",
            """
SELECT instalacion AS "Instalación", modelo AS "Modelo", version_app AS "Versión",
       registrado AS "Registrada", busquedas AS "Búsquedas",
       busquedas_con_escenario AS "Con escenario", eventos AS "Eventos",
       ultima_busqueda AS "Última búsqueda", ultima_recepcion AS "Último envío"
FROM panel.instalaciones
ORDER BY ultima_recepcion DESC NULLS LAST, registrado DESC LIMIT 200""",
            (0, 25, 24, 7),
            ayuda="Una fila por instalación que ha activado el envío de métricas. Si alguien "
            "borra sus métricas desde la app, su instalación desaparece de aquí.",
        ),
        _tabla(
            "Escenarios de la evaluación",
            """
SELECT id AS "Id", nombre AS "Escenario", busquedas AS "Búsquedas",
       encontradas AS "Encontradas", primera AS "Primera", ultima AS "Última"
FROM panel.escenarios ORDER BY id""",
            (0, 32, 12, 7),
            ancha="Escenario",
            ayuda="El id es el que elige la app en Ajustes → Evaluación. Se crean con "
            "«python -m plataforma.escenarios crear».",
        ),
        _tabla(
            "Almacenamiento",
            """
SELECT tabla AS "Tabla", filas AS "Filas (aprox.)", bytes AS "Tamaño"
FROM panel.almacenamiento ORDER BY bytes DESC""",
            (12, 32, 12, 7),
            sobrescrituras=[
                {
                    "matcher": {"id": "byName", "options": "Tamaño"},
                    "properties": [{"id": "unit", "value": "bytes"}],
                }
            ],
            ayuda="Filas según las estadísticas de PostgreSQL (con unos segundos de retraso) y "
            "tamaño con índices.",
        ),
        _tabla(
            "Últimos lotes recibidos",
            """
SELECT recibida AS "Recibida", id::text AS "Búsqueda", instalacion AS "Instalación",
       escenario AS "Escenario", resultado AS "Resultado", eventos AS "Eventos",
       retraso_s AS "Retraso", modelo AS "Modelo", version_app AS "Versión"
FROM panel.recepciones
ORDER BY recibida DESC LIMIT 100""",
            (0, 39, 24, 9),
            ancha="Escenario",
            unidades={"Retraso": "s"},  # aquí sí conviene que Grafana pase a horas o días
            sobrescrituras=[
                {
                    "matcher": {"id": "byName", "options": "Búsqueda"},
                    "properties": [
                        {
                            "id": "links",
                            "value": [
                                {
                                    "title": "Ver el detalle de esta búsqueda",
                                    "url": "/d/tfg-busqueda/?var-busqueda=${__value.raw}"
                                    "&${__url_time_range}",
                                }
                            ],
                        }
                    ],
                }
            ],
            ayuda="Retraso = desde que terminó la búsqueda hasta que llegó al servidor (la app "
            "guarda las búsquedas y las envía cuando hay red).",
        ),
    ]
    return _tablero(
        "tfg-administracion",
        "Administración de la plataforma",
        "Cuentas y sesiones abiertas, instalaciones, llegada de las métricas, progreso de la "
        "evaluación y espacio en disco. Sin emails ni contenido de los usuarios.",
        paneles,
        variables=[],
    )


# ---------------------------------------------------------------------------- salida

TABLEROS = {
    "resultados": resultados,
    "rendimiento": rendimiento,
    "busqueda": busqueda,
    "administracion": administracion,
}


def generar() -> dict[str, str]:
    """Nombre de fichero → contenido JSON de cada panel, tal como se versiona."""
    return {
        f"{nombre}.json": json.dumps(crear(), ensure_ascii=False, indent=2) + "\n"
        for nombre, crear in TABLEROS.items()
    }


def main() -> int:
    DESTINO.mkdir(parents=True, exist_ok=True)
    for fichero, contenido in generar().items():
        (DESTINO / fichero).write_text(contenido, encoding="utf-8")
        print(f"Escrito grafana/paneles/{fichero}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
