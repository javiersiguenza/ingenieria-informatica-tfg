# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Consultas de lectura del panel. Siempre con columnas explícitas: el rol admin_gestion no
puede leer los hashes de contraseñas ni de tokens, así que un «SELECT *» fallaría (falla seguro).

Ninguna consulta cruza cuentas con métricas (AD-16): no hay nada con qué cruzarlas.
"""

import uuid
from dataclasses import dataclass

from sqlalchemy import text
from sqlalchemy.orm import Session

from plataforma.admin.seguridad import enmascarar_email

POR_PAGINA = 25
TIEMPO_MAXIMO_MS = 180_000  # D15
# Búsquedas que conviene revisar antes de analizar (p. ej. las de 274 s y 765 s del 2026-11-23,
# que contaron el tiempo en segundo plano): más largas que el tiempo máximo, muy pocos fotogramas
# por segundo o sin ningún evento.
SOSPECHOSA = f"""(s.duracion_ms > {TIEMPO_MAXIMO_MS + 5000}
    OR (s.fps_medio IS NOT NULL AND s.fps_medio < 5)
    OR NOT EXISTS (SELECT 1 FROM evento e WHERE e.sesion_id = s.id))"""
ESTADOS = {
    "incluidas": "s.motivo_exclusion IS NULL",
    "excluidas": "s.motivo_exclusion IS NOT NULL",
    "sospechosas": f"s.motivo_exclusion IS NULL AND {SOSPECHOSA}",
    "todas": "true",
}
MOTIVOS = {
    "segundo_plano": "Contó tiempo en segundo plano",
    "prueba_fallida": "Prueba fallida",
    "error_protocolo": "Error en el protocolo",
    "duplicada": "Duplicada",
    "otro": "Otro motivo",
}


def _filas(bd: Session, sql: str, **p) -> list:
    return list(bd.execute(text(sql), p).mappings())


def _una(bd: Session, sql: str, **p):
    return bd.execute(text(sql), p).mappings().one_or_none()


# --------------------------------------------------------------------------------- inicio


def kpis(bd: Session) -> dict:
    return dict(
        _una(
            bd,
            f"""
            SELECT
              (SELECT count(*) FROM sesion_busqueda s
                WHERE s.inicio >= date_trunc('day', now())
                  AND s.motivo_exclusion IS NULL) AS busquedas_hoy,
              (SELECT count(*) FROM sesion_busqueda s
                WHERE s.inicio >= now() - interval '7 days'
                  AND s.motivo_exclusion IS NULL) AS busquedas_7d,
              (SELECT avg((s.resultado = 'encontrado')::int) FROM sesion_busqueda s
                WHERE s.inicio >= now() - interval '7 days'
                  AND s.motivo_exclusion IS NULL) AS exito_7d,
              (SELECT count(*) FROM sesion_busqueda s) AS busquedas_total,
              (SELECT count(*) FROM sesion_busqueda s
                WHERE s.motivo_exclusion IS NOT NULL) AS excluidas,
              (SELECT count(*) FROM sesion_busqueda s
                WHERE s.motivo_exclusion IS NULL AND {SOSPECHOSA}) AS sospechosas,
              (SELECT count(*) FROM cuenta) AS cuentas,
              (SELECT count(*) FROM cuenta WHERE bloqueada_en IS NOT NULL) AS bloqueadas,
              (SELECT count(DISTINCT familia_id) FROM token_refresco
                WHERE revocado IS NULL AND caduca > now()) AS sesiones_abiertas,
              (SELECT count(DISTINCT familia_id) FROM token_refresco
                WHERE creado > now() - interval '15 minutes') AS sesiones_en_uso,
              (SELECT count(*) FROM dispositivo) AS instalaciones,
              (SELECT max(recibida) FROM sesion_busqueda) AS ultimo_lote,
              (SELECT count(*) FROM escenario WHERE NOT archivado) AS escenarios_activos,
              pg_database_size(current_database()) AS bd_bytes
            """,
        )
    )


def busquedas_por_dia(bd: Session, dias: int = 14) -> list:
    return _filas(
        bd,
        """
        SELECT d::date AS dia,
               count(s.id) AS total,
               count(s.id) FILTER (WHERE s.resultado = 'encontrado') AS encontradas
        FROM generate_series(date_trunc('day', now()) - make_interval(days => :dias - 1),
                             date_trunc('day', now()), interval '1 day') d
        LEFT JOIN sesion_busqueda s
          ON date_trunc('day', s.inicio) = d AND s.motivo_exclusion IS NULL
        GROUP BY d ORDER BY d
        """,
        dias=dias,
    )


def recepcion_cerrada(bd: Session) -> bool:
    fila = _una(bd, "SELECT valor FROM configuracion WHERE clave = 'metricas_cerradas'")
    return bool(fila and fila["valor"] is True)


def ultimas_acciones(bd: Session, n: int = 6) -> list:
    return _filas(
        bd,
        "SELECT momento, administrador, accion, objetivo, resultado FROM auditoria "
        "ORDER BY id DESC LIMIT :n",
        n=n,
    )


ACCIONES_LEGIBLES = {
    "entrar": "entró en el panel",
    "entrar_fallido": "intento de entrada fallido",
    "salir": "salió del panel",
    "escenario_crear": "creó un escenario",
    "escenario_renombrar": "renombró un escenario",
    "escenario_archivar": "archivó un escenario",
    "escenario_restaurar": "restauró un escenario",
    "busqueda_excluir": "apartó una búsqueda",
    "busqueda_incluir": "incluyó una búsqueda",
    "cuenta_cerrar_sesiones": "cerró las sesiones de una cuenta",
    "cuenta_bloquear": "bloqueó una cuenta",
    "cuenta_desbloquear": "desbloqueó una cuenta",
    "cuenta_ver_email": "vio un email",
    "cuenta_exportar": "exportó los datos de una cuenta",
    "cuenta_borrar": "borró una cuenta",
    "instalacion_borrar": "borró una instalación",
    "evaluacion_exportar": "exportó la evaluación",
    "metricas_cerrar": "cerró la recepción de métricas",
    "metricas_abrir": "abrió la recepción de métricas",
    "configuracion_app": "cambió la configuración de la app",
    "copia_pedir": "pidió una copia de seguridad",
}
RESULTADOS_LEGIBLES = {"encontrado": "encontrada", "tiempo": "tiempo agotado",
                       "cancelado": "cancelada"}


def actividad(bd: Session, desde, limite: int = 20) -> list[dict]:
    """Lo que ha pasado en la plataforma después de `desde`, del más antiguo al más reciente:
    búsquedas recibidas, cuentas e instalaciones nuevas, sesiones de la app renovadas y acciones
    del panel. Sin emails ni nada que relacione cuentas con métricas."""
    filas = _filas(
        bd,
        """
        SELECT * FROM (
          SELECT recibida AS momento, 'busqueda' AS tipo, s.id::text AS clave,
                 coalesce(s.objeto_en, 'objeto descrito') AS a, s.resultado AS b,
                 round(s.duracion_ms / 1000.0, 1)::text AS c
          FROM sesion_busqueda s WHERE recibida > :desde
          UNION ALL
          SELECT creada, 'cuenta', id::text, left(id::text, 8), NULL, NULL
          FROM cuenta WHERE creada > :desde
          UNION ALL
          SELECT registrado, 'instalacion', id::text, left(id::text, 8), modelo, version_app
          FROM dispositivo WHERE registrado > :desde
          UNION ALL
          SELECT creado, 'sesion', id::text, left(cuenta_id::text, 8), NULL, NULL
          FROM token_refresco WHERE creado > :desde
          UNION ALL
          SELECT momento, 'panel', id::text, coalesce(administrador, '—'), accion, resultado
          FROM auditoria WHERE momento > :desde
        ) a ORDER BY momento DESC LIMIT :limite
        """,
        desde=desde,
        limite=limite,
    )
    salida = []
    for f in reversed(filas):
        tipo, enlace = f["tipo"], None
        if tipo == "busqueda":
            texto = f"Búsqueda de «{f['a']}»: {RESULTADOS_LEGIBLES.get(f['b'], f['b'])}, {f['c']} s"
            enlace = f"/busquedas/{f['clave']}"
        elif tipo == "cuenta":
            texto, enlace = f"Cuenta nueva {f['a']}", f"/cuentas/{f['clave']}"
        elif tipo == "instalacion":
            texto = f"Instalación nueva {f['a']} · {f['b']} · {f['c']}"
            enlace = f"/instalaciones#i-{f['clave']}"
        elif tipo == "sesion":
            texto = f"La app de la cuenta {f['a']} renovó su sesión"
        else:
            texto = f"{f['a']} {ACCIONES_LEGIBLES.get(f['b'], f['b'].replace('_', ' '))}"
            if f["c"] != "ok":
                texto += f" ({f['c']})"
        salida.append({"clave": f"{tipo}:{f['clave']}", "tipo": tipo, "texto": texto,
                       "enlace": enlace, "momento": f["momento"]})
    return salida


# ----------------------------------------------------------------------------- evaluación


def escenarios(bd: Session) -> list:
    return _filas(
        bd,
        """
        SELECT e.id, e.nombre, e.archivado,
               count(s.id) FILTER (WHERE s.motivo_exclusion IS NULL) AS busquedas,
               count(s.id) FILTER (WHERE s.motivo_exclusion IS NULL
                                     AND s.resultado = 'encontrado') AS encontradas,
               count(s.id) FILTER (WHERE s.motivo_exclusion IS NOT NULL) AS excluidas,
               percentile_cont(0.5) WITHIN GROUP (ORDER BY s.duracion_ms)
                   FILTER (WHERE s.motivo_exclusion IS NULL AND s.resultado = 'encontrado')
                   / 1000.0 AS mediana_s,
               max(s.inicio) AS ultima,
               count(s.id) AS total
        FROM escenario e
        LEFT JOIN sesion_busqueda s ON s.escenario_id = e.id
        GROUP BY e.id ORDER BY e.archivado, e.id
        """,
    )


def progreso_evaluacion(bd: Session) -> dict:
    """Búsquedas válidas con escenario, frente al objetivo de OE9."""
    return dict(
        _una(
            bd,
            """
            SELECT count(*) AS validas,
                   count(*) FILTER (WHERE resultado = 'encontrado') AS encontradas
            FROM sesion_busqueda WHERE escenario_id IS NOT NULL AND motivo_exclusion IS NULL
            """,
        )
    )


_COLUMNAS_BUSQUEDA = f"""s.id, left(s.dispositivo_id::text, 8) AS instalacion, s.objeto_en,
       s.origen_vector, s.resultado, s.duracion_ms, s.fps_medio, s.inicio, s.recibida,
       s.motivo_exclusion, s.escenario_id, coalesce(e.nombre, '') AS escenario,
       (SELECT count(*) FROM evento ev WHERE ev.sesion_id = s.id) AS eventos,
       {SOSPECHOSA} AS sospechosa"""


def feed(bd: Session, n: int = 10) -> list:
    return _filas(
        bd,
        f"SELECT {_COLUMNAS_BUSQUEDA} FROM sesion_busqueda s "
        "LEFT JOIN escenario e ON e.id = s.escenario_id ORDER BY s.recibida DESC, s.inicio DESC "
        "LIMIT :n",
        n=n,
    )


@dataclass(frozen=True)
class FiltroBusquedas:
    estado: str = "incluidas"
    escenario: int | None = None
    resultado: str | None = None
    pagina: int = 1


def busquedas(bd: Session, f: FiltroBusquedas) -> tuple[list, int]:
    condiciones = [ESTADOS.get(f.estado, ESTADOS["incluidas"])]
    p: dict = {}
    if f.escenario is not None:
        condiciones.append("s.escenario_id = :esc")
        p["esc"] = f.escenario
    if f.resultado in ("encontrado", "cancelado", "tiempo"):
        condiciones.append("s.resultado = :res")
        p["res"] = f.resultado
    donde = " AND ".join(condiciones)
    total = bd.execute(
        text(f"SELECT count(*) FROM sesion_busqueda s WHERE {donde}"), p
    ).scalar_one()
    filas = _filas(
        bd,
        f"SELECT {_COLUMNAS_BUSQUEDA} FROM sesion_busqueda s "
        f"LEFT JOIN escenario e ON e.id = s.escenario_id WHERE {donde} "
        "ORDER BY s.inicio DESC LIMIT :lim OFFSET :off",
        **p,
        lim=POR_PAGINA,
        off=(max(f.pagina, 1) - 1) * POR_PAGINA,
    )
    return filas, total


def busqueda(bd: Session, ident: uuid.UUID):
    return _una(
        bd,
        f"SELECT {_COLUMNAS_BUSQUEDA}, d.modelo, d.version_app FROM sesion_busqueda s "
        "JOIN dispositivo d ON d.id = s.dispositivo_id "
        "LEFT JOIN escenario e ON e.id = s.escenario_id WHERE s.id = :id",
        id=ident,
    )


def eventos(bd: Session, ident: uuid.UUID) -> list:
    return _filas(
        bd, "SELECT tipo, t_ms, datos FROM evento WHERE sesion_id = :id ORDER BY t_ms, id",
        id=ident,
    )


def exportacion(bd: Session, escenario: int | None) -> list:
    """Búsquedas válidas (no apartadas) para el análisis de V04, sin nada que identifique la
    instalación salvo un prefijo de su id."""
    filtro = "AND s.escenario_id = :esc" if escenario is not None else ""
    return _filas(
        bd,
        f"""
        SELECT s.id, coalesce(e.nombre, '') AS escenario, s.objeto_en, s.origen_vector,
               s.resultado, s.duracion_ms, s.fps_medio, s.inicio,
               (SELECT min(ev.t_ms) FROM evento ev WHERE ev.sesion_id = s.id
                  AND ev.tipo = 'deteccion' AND ev.datos ->> 'hito' = 'localizado')
                   AS localizado_ms,
               (SELECT count(*) FROM evento ev WHERE ev.sesion_id = s.id
                  AND ev.tipo = 'aviso') AS avisos,
               left(s.dispositivo_id::text, 8) AS instalacion
        FROM sesion_busqueda s LEFT JOIN escenario e ON e.id = s.escenario_id
        WHERE s.motivo_exclusion IS NULL {filtro}
        ORDER BY s.inicio
        """,
        **({"esc": escenario} if escenario is not None else {}),
    )


# -------------------------------------------------------------------------------- cuentas


def cuentas(bd: Session, pagina: int = 1) -> tuple[list, int]:
    total = bd.execute(text("SELECT count(*) FROM cuenta")).scalar_one()
    filas = _filas(
        bd,
        """
        SELECT c.id, c.email, c.creada, c.bloqueada_en,
               (SELECT count(DISTINCT t.familia_id) FROM token_refresco t
                 WHERE t.cuenta_id = c.id AND t.revocado IS NULL AND t.caduca > now())
                   AS sesiones_abiertas,
               (SELECT max(t.creado) FROM token_refresco t WHERE t.cuenta_id = c.id)
                   AS ultima_actividad,
               (SELECT count(*) FROM objeto_personal o WHERE o.cuenta_id = c.id) AS objetos
        FROM cuenta c ORDER BY c.creada DESC LIMIT :lim OFFSET :off
        """,
        lim=POR_PAGINA,
        off=(max(pagina, 1) - 1) * POR_PAGINA,
    )
    return [_sin_email(f) for f in filas], total


def _sin_email(fila) -> dict:
    datos = dict(fila)
    datos["email_oculto"] = enmascarar_email(datos.pop("email"))
    return datos


def cuenta(bd: Session, ident: uuid.UUID) -> dict | None:
    fila = _una(
        bd,
        """
        SELECT c.id, c.email, c.creada, c.bloqueada_en,
               (SELECT count(*) FROM objeto_personal o WHERE o.cuenta_id = c.id) AS objetos,
               p.velocidad_voz, p.intensidad_haptica, p.guia_sonora, p.actualizada
        FROM cuenta c LEFT JOIN preferencias p ON p.cuenta_id = c.id WHERE c.id = :id
        """,
        id=ident,
    )
    return None if fila is None else _sin_email(fila)


def id_de_email(bd: Session, email: str) -> uuid.UUID | None:
    return bd.execute(
        text("SELECT id FROM cuenta WHERE email = :e"), {"e": email.strip().lower()}
    ).scalar_one_or_none()


def email_de(bd: Session, ident: uuid.UUID) -> str | None:
    return bd.execute(text("SELECT email FROM cuenta WHERE id = :id"), {"id": ident}).scalar()


def sesiones_de_cuenta(bd: Session, ident: uuid.UUID) -> list:
    return _filas(
        bd,
        """
        SELECT left(familia_id::text, 8) AS sesion, min(creado) AS inicio,
               max(creado) AS ultima_actividad, max(caduca) AS caduca,
               bool_or(revocado IS NULL AND caduca > now()) AS abierta
        FROM token_refresco WHERE cuenta_id = :id
        GROUP BY familia_id ORDER BY max(creado) DESC
        """,
        id=ident,
    )


def exportacion_de_cuenta(bd: Session, ident: uuid.UUID) -> dict:
    """Derechos de acceso y portabilidad (art. 15 y 20 RGPD): todo lo que la plataforma guarda
    de la cuenta, sin los hashes (no son datos del interesado sino de la seguridad)."""
    c = _una(bd, "SELECT id, email, creada, bloqueada_en FROM cuenta WHERE id = :id", id=ident)
    p = _una(
        bd,
        "SELECT velocidad_voz, intensidad_haptica, guia_sonora, actualizada FROM preferencias "
        "WHERE cuenta_id = :id",
        id=ident,
    )
    o = _filas(
        bd,
        "SELECT alias, descripcion_en, creado, actualizado FROM objeto_personal "
        "WHERE cuenta_id = :id ORDER BY creado",
        id=ident,
    )
    s = sesiones_de_cuenta(bd, ident)
    return {
        "cuenta": dict(c) if c else None,
        "preferencias": dict(p) if p else None,
        "objetos_personales": [dict(x) for x in o],
        "sesiones": [dict(x) for x in s],
    }


# -------------------------------------------------------------------------- instalaciones


def instalaciones(bd: Session) -> list:
    return _filas(
        bd,
        """
        SELECT d.id, left(d.id::text, 8) AS corto, d.modelo, d.version_app, d.registrado,
               count(s.id) AS busquedas, max(s.recibida) AS ultima_recepcion
        FROM dispositivo d LEFT JOIN sesion_busqueda s ON s.dispositivo_id = d.id
        GROUP BY d.id ORDER BY max(s.recibida) DESC NULLS LAST, d.registrado DESC
        """,
    )


# ------------------------------------------------------------------------------ auditoría


def auditoria(bd: Session, accion: str | None, pagina: int = 1) -> tuple[list, int]:
    donde = "WHERE accion = :a" if accion else ""
    p = {"a": accion} if accion else {}
    total = bd.execute(text(f"SELECT count(*) FROM auditoria {donde}"), p).scalar_one()
    filas = _filas(
        bd,
        f"SELECT momento, administrador, accion, objetivo, motivo, resultado, ip "
        f"FROM auditoria {donde} ORDER BY id DESC LIMIT :lim OFFSET :off",
        **p,
        lim=POR_PAGINA,
        off=(max(pagina, 1) - 1) * POR_PAGINA,
    )
    return filas, total


# ------------------------------------------------------------------------- búsqueda global


def buscar(bd: Session, q: str) -> list[tuple[str, str, str]]:
    """Resultados de la barra de búsqueda (⌘K): (tipo, texto, enlace). Por prefijo de id o por
    nombre de escenario; nunca por email (eso va por su formulario, sin quedar en la URL)."""
    q = q.strip().lower()
    if not q or len(q) > 60:
        return []
    salida = []
    if all(c in "0123456789abcdef-" for c in q) and len(q) >= 4:
        patron = q + "%"
        for f in _filas(bd, "SELECT id FROM sesion_busqueda WHERE id::text LIKE :p LIMIT 5",
                        p=patron):
            salida.append(("Búsqueda", str(f["id"]), f"/busquedas/{f['id']}"))
        for f in _filas(bd, "SELECT id FROM cuenta WHERE id::text LIKE :p LIMIT 5", p=patron):
            salida.append(("Cuenta", str(f["id"])[:8], f"/cuentas/{f['id']}"))
        for f in _filas(bd, "SELECT id FROM dispositivo WHERE id::text LIKE :p LIMIT 5",
                        p=patron):
            salida.append(("Instalación", str(f["id"])[:8], f"/instalaciones#i-{f['id']}"))
    for f in _filas(
        bd, "SELECT id, nombre FROM escenario WHERE lower(nombre) LIKE :p ORDER BY id LIMIT 5",
        p=f"%{q.replace('%', '').replace('_', '')}%",
    ):
        salida.append(("Escenario", f["nombre"], f"/busquedas?escenario={f['id']}&estado=todas"))
    return salida
