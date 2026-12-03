# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Módulos del panel: evaluación, búsquedas, cuentas, instalaciones y auditoría.

Toda acción que cambia algo: formulario POST con token CSRF, auditoría en la misma transacción
y redirección con un aviso. Las destructivas o que revelan datos personales piden además motivo
y un código TOTP nuevo (y, para borrar, teclear el identificador).
"""

import csv
import io
import json
import uuid
from datetime import UTC, datetime, timedelta

from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import HTMLResponse, Response
from sqlalchemy import text
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from plataforma.admin import acceso, consultas
from plataforma.admin.auditoria import auditar
from plataforma.admin.configuracion import AjustesAdmin
from plataforma.admin.web import BD, Admin, Ajustes, Formulario, ip_de, pagina, volver

rutas = APIRouter()


# ------------------------------------------------------------------------------- comunes


def confirmar(
    bd: Session,
    ajustes: AjustesAdmin,
    admin: acceso.AdminEnSesion,
    datos: dict[str, str],
    *,
    confirmacion: str | None = None,
) -> str | None:
    """Comprueba motivo, confirmación y código TOTP de una acción crítica. Devuelve el código
    de error o None. El código TOTP se gasta en la transacción de la acción (sin commit aquí)."""
    if len(datos.get("motivo", "").strip()) < 5:
        return "motivo"
    if confirmacion is not None and datos.get("confirmacion", "").strip().lower() != confirmacion:
        return "confirmacion"
    if not acceso.reautenticar(bd, ajustes, admin, datos.get("codigo", "")):
        return "codigo"
    return None


def auditar_accion(bd: Session, request: Request, admin, accion: str, objetivo=None, motivo=None):
    auditar(bd, accion, administrador=admin.usuario, objetivo=objetivo, motivo=motivo,
            ip=ip_de(request))


def _uuid(texto: str) -> uuid.UUID:
    try:
        return uuid.UUID(texto)
    except ValueError:
        raise HTTPException(404) from None


def _entero(texto: str | None, defecto: int | None = None) -> int | None:
    try:
        return int(texto) if texto not in (None, "") else defecto
    except ValueError:
        return defecto


def alertas(servicios, caducidad, recursos, copias, kpis, cerrada, vigila_copias) -> list:
    """Reglas fijas: (nivel, texto). Nivel «peligro» o «atencion»."""
    salida = []
    for s in servicios:
        if s.estado == "caido":
            salida.append(("peligro", f"{s.nombre} no responde ({s.detalle})."))
    if caducidad is not None:
        dias = (caducidad - datetime.now(UTC)).days
        if dias < 21:
            salida.append(("peligro" if dias < 7 else "atencion",
                           f"El certificado HTTPS caduca en {dias} días."))
    if recursos.disco_pct > 80:
        salida.append(("peligro", f"Disco al {recursos.disco_pct:.0f} %."))
    if recursos.memoria_pct is not None and recursos.memoria_pct > 90:
        salida.append(("atencion", f"Memoria al {recursos.memoria_pct:.0f} % (sin swap)."))
    if vigila_copias:
        if not copias:
            salida.append(("peligro", "No hay copias de seguridad o no se pueden leer."))
        elif datetime.now(UTC) - copias[0].fecha > timedelta(hours=26):
            salida.append(("peligro", "La última copia de seguridad tiene más de 26 horas."))
    if kpis["sospechosas"]:
        salida.append(("atencion", f"{kpis['sospechosas']} búsquedas sospechosas sin revisar."))
    if cerrada:
        salida.append(("atencion", "La recepción de métricas está cerrada."))
    return salida


# ---------------------------------------------------------------------------- evaluación


@rutas.get("/evaluacion", response_class=HTMLResponse)
def evaluacion(request: Request, admin: Admin, bd: BD, ajustes: Ajustes):
    return pagina(
        request,
        "evaluacion.html",
        escenarios=consultas.escenarios(bd),
        progreso=consultas.progreso_evaluacion(bd),
        objetivo=ajustes.objetivo_busquedas,
        feed=consultas.feed(bd),
        kpis=consultas.kpis(bd),
    )


@rutas.get("/f/feed", response_class=HTMLResponse)
def fragmento_feed(request: Request, admin: Admin, bd: BD):
    return pagina(request, "_feed.html", feed=consultas.feed(bd))


@rutas.post("/escenarios")
def crear_escenario(request: Request, admin: Admin, datos: Formulario, bd: BD):
    nombre = datos.get("nombre", "").strip()
    try:
        nuevo = bd.execute(
            text("INSERT INTO escenario (nombre) VALUES (:n) RETURNING id"), {"n": nombre}
        ).scalar_one()
    except IntegrityError:
        bd.rollback()
        return volver("/evaluacion", error="nombre")
    auditar_accion(bd, request, admin, "escenario_crear", objetivo=f"{nuevo} · {nombre}")
    bd.commit()
    return volver("/evaluacion", aviso="escenario_creado")


@rutas.post("/escenarios/{ident}/renombrar")
def renombrar_escenario(request: Request, ident: int, admin: Admin, datos: Formulario, bd: BD):
    if bd.execute(text("SELECT count(*) FROM sesion_busqueda WHERE escenario_id = :i"),
                  {"i": ident}).scalar_one():
        return volver("/evaluacion", error="con_busquedas")
    nombre = datos.get("nombre", "").strip()
    try:
        filas = bd.execute(text("UPDATE escenario SET nombre = :n WHERE id = :i"),
                           {"n": nombre, "i": ident}).rowcount
    except IntegrityError:
        bd.rollback()
        return volver("/evaluacion", error="nombre")
    if not filas:
        raise HTTPException(404)
    auditar_accion(bd, request, admin, "escenario_renombrar", objetivo=f"{ident} · {nombre}")
    bd.commit()
    return volver("/evaluacion", aviso="escenario_renombrado")


@rutas.post("/escenarios/{ident}/archivar")
def archivar_escenario(request: Request, ident: int, admin: Admin, datos: Formulario, bd: BD):
    archivar = datos.get("archivar") == "1"
    filas = bd.execute(text("UPDATE escenario SET archivado = :a WHERE id = :i"),
                       {"a": archivar, "i": ident}).rowcount
    if not filas:
        raise HTTPException(404)
    auditar_accion(bd, request, admin,
                   "escenario_archivar" if archivar else "escenario_restaurar", objetivo=str(ident))
    bd.commit()
    return volver("/evaluacion", aviso="escenario_archivado" if archivar else
                  "escenario_restaurado")


@rutas.get("/evaluacion/exportar.csv")
def exportar(request: Request, admin: Admin, bd: BD, escenario: str = ""):
    esc = _entero(escenario)
    filas = consultas.exportacion(bd, esc)
    salida = io.StringIO()
    escritor = csv.writer(salida, delimiter=";")
    columnas = ["id", "escenario", "objeto_en", "origen_vector", "resultado", "duracion_ms",
                "fps_medio", "inicio", "localizado_ms", "avisos", "instalacion"]
    escritor.writerow(columnas)
    for f in filas:
        escritor.writerow([f[c].isoformat() if c == "inicio" else f[c] for c in columnas])
    auditar_accion(bd, request, admin, "evaluacion_exportar",
                   objetivo=f"escenario {esc}" if esc else "todas", motivo=f"{len(filas)} filas")
    bd.commit()
    nombre = f"rastro-evaluacion-{esc or 'todas'}-{datetime.now(UTC):%Y%m%d-%H%M}.csv"
    return Response(
        "﻿" + salida.getvalue(),  # BOM: Excel y Numbers lo abren con tildes
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="{nombre}"'},
    )


# ----------------------------------------------------------------------------- búsquedas


@rutas.get("/busquedas", response_class=HTMLResponse)
def busquedas(request: Request, admin: Admin, bd: BD, estado: str = "incluidas",
              escenario: str = "", resultado: str = "", pagina_n: int = 1):
    filtro = consultas.FiltroBusquedas(
        estado=estado if estado in consultas.ESTADOS else "incluidas",
        escenario=_entero(escenario),
        resultado=resultado or None,
        pagina=max(pagina_n, 1),
    )
    filas, total = consultas.busquedas(bd, filtro)
    return pagina(
        request, "busquedas.html", filas=filas, total=total, filtro=filtro,
        escenarios=consultas.escenarios(bd), por_pagina=consultas.POR_PAGINA,
        estados=list(consultas.ESTADOS), motivos=consultas.MOTIVOS,
    )


@rutas.get("/busquedas/{ident}", response_class=HTMLResponse)
def busqueda(request: Request, ident: str, admin: Admin, bd: BD):
    clave = _uuid(ident)
    fila = consultas.busqueda(bd, clave)
    if fila is None:
        raise HTTPException(404)
    eventos = consultas.eventos(bd, clave)
    latencias = [e for e in eventos if e["tipo"] == "latencia"]
    return pagina(request, "busqueda.html", b=fila, eventos=eventos, latencias=latencias,
                  motivos=consultas.MOTIVOS)


@rutas.post("/busquedas/{ident}/exclusion")
def excluir_busqueda(request: Request, ident: str, admin: Admin, datos: Formulario, bd: BD):
    clave = _uuid(ident)
    motivo = datos.get("motivo_exclusion") or None
    if motivo is not None and motivo not in consultas.MOTIVOS:
        return volver(f"/busquedas/{clave}", error="motivo_exclusion")
    filas = bd.execute(
        text("UPDATE sesion_busqueda SET motivo_exclusion = :m WHERE id = :i"),
        {"m": motivo, "i": clave},
    ).rowcount
    if not filas:
        raise HTTPException(404)
    auditar_accion(bd, request, admin, "busqueda_excluir" if motivo else "busqueda_incluir",
                   objetivo=str(clave), motivo=motivo)
    bd.commit()
    destino = datos.get("volver", "")
    destino = destino if destino.startswith("/busquedas") else f"/busquedas/{clave}"
    return volver(destino.split("?")[0], aviso="busqueda_excluida" if motivo else
                  "busqueda_incluida")


# ------------------------------------------------------------------------------- cuentas


@rutas.get("/cuentas", response_class=HTMLResponse)
def cuentas(request: Request, admin: Admin, bd: BD, pagina_n: int = 1):
    filas, total = consultas.cuentas(bd, pagina_n)
    return pagina(request, "cuentas.html", filas=filas, total=total, pagina_n=max(pagina_n, 1),
                  por_pagina=consultas.POR_PAGINA)


@rutas.post("/cuentas/buscar")
def buscar_cuenta(request: Request, admin: Admin, datos: Formulario, bd: BD):
    """Por email exacto y por POST: el email no queda en la URL ni en ningún registro."""
    ident = consultas.id_de_email(bd, datos.get("email", "")[:254])
    if ident is None:
        return volver("/cuentas", error="no_encontrada")
    return volver(f"/cuentas/{ident}")


def _ficha(request: Request, bd: Session, clave: uuid.UUID, **extra):
    fila = consultas.cuenta(bd, clave)
    if fila is None:
        raise HTTPException(404)
    return pagina(request, "cuenta.html", c=fila, sesiones=consultas.sesiones_de_cuenta(bd, clave),
                  **extra)


@rutas.get("/cuentas/{ident}", response_class=HTMLResponse)
def cuenta(request: Request, ident: str, admin: Admin, bd: BD):
    return _ficha(request, bd, _uuid(ident))


@rutas.post("/cuentas/{ident}/email", response_class=HTMLResponse)
def ver_email(request: Request, ident: str, admin: Admin, datos: Formulario, bd: BD,
              ajustes: Ajustes):
    clave = _uuid(ident)
    error = confirmar(bd, ajustes, admin, datos)
    if error:
        return volver(f"/cuentas/{clave}", error=error)
    email = consultas.email_de(bd, clave)
    if email is None:
        raise HTTPException(404)
    auditar_accion(bd, request, admin, "cuenta_ver_email", objetivo=str(clave),
                   motivo=datos.get("motivo"))
    bd.commit()
    return _ficha(request, bd, clave, email_visible=email)


@rutas.post("/cuentas/{ident}/sesiones")
def cerrar_sesiones(request: Request, ident: str, admin: Admin, datos: Formulario, bd: BD):
    clave = _uuid(ident)
    if len(datos.get("motivo", "").strip()) < 5:
        return volver(f"/cuentas/{clave}", error="motivo")
    bd.execute(text("UPDATE token_refresco SET revocado = now() "
                    "WHERE cuenta_id = :i AND revocado IS NULL"), {"i": clave})
    auditar_accion(bd, request, admin, "cuenta_cerrar_sesiones", objetivo=str(clave),
                   motivo=datos.get("motivo"))
    bd.commit()
    return volver(f"/cuentas/{clave}", aviso="sesiones_cerradas")


@rutas.post("/cuentas/{ident}/bloqueo")
def bloquear(request: Request, ident: str, admin: Admin, datos: Formulario, bd: BD,
             ajustes: Ajustes):
    clave = _uuid(ident)
    bloquear = datos.get("bloquear") == "1"
    error = confirmar(bd, ajustes, admin, datos)
    if error:
        return volver(f"/cuentas/{clave}", error=error)
    filas = bd.execute(
        text("UPDATE cuenta SET bloqueada_en = CASE WHEN :b THEN now() END WHERE id = :i"),
        {"b": bloquear, "i": clave},
    ).rowcount
    if not filas:
        raise HTTPException(404)
    if bloquear:  # las sesiones abiertas dejan de valer al momento
        bd.execute(text("UPDATE token_refresco SET revocado = now() "
                        "WHERE cuenta_id = :i AND revocado IS NULL"), {"i": clave})
    auditar_accion(bd, request, admin, "cuenta_bloquear" if bloquear else "cuenta_desbloquear",
                   objetivo=str(clave), motivo=datos.get("motivo"))
    bd.commit()
    return volver(f"/cuentas/{clave}", aviso="cuenta_bloqueada" if bloquear else
                  "cuenta_desbloqueada")


@rutas.post("/cuentas/{ident}/exportar")
def exportar_cuenta(request: Request, ident: str, admin: Admin, datos: Formulario, bd: BD,
                    ajustes: Ajustes):
    clave = _uuid(ident)
    error = confirmar(bd, ajustes, admin, datos)
    if error:
        return volver(f"/cuentas/{clave}", error=error)
    contenido = consultas.exportacion_de_cuenta(bd, clave)
    if contenido["cuenta"] is None:
        raise HTTPException(404)
    auditar_accion(bd, request, admin, "cuenta_exportar", objetivo=str(clave),
                   motivo=datos.get("motivo"))
    bd.commit()
    cuerpo = json.dumps(
        {"formato": 1, "exportado": datetime.now(UTC).isoformat(), **contenido},
        ensure_ascii=False, indent=2, default=str,
    )
    return Response(cuerpo, media_type="application/json", headers={
        "Content-Disposition": f'attachment; filename="rastro-cuenta-{str(clave)[:8]}.json"'})


@rutas.post("/cuentas/{ident}/borrar")
def borrar_cuenta(request: Request, ident: str, admin: Admin, datos: Formulario, bd: BD,
                  ajustes: Ajustes):
    clave = _uuid(ident)
    error = confirmar(bd, ajustes, admin, datos, confirmacion=str(clave)[:8])
    if error:
        return volver(f"/cuentas/{clave}", error=error)
    if not bd.execute(text("DELETE FROM cuenta WHERE id = :i"), {"i": clave}).rowcount:
        raise HTTPException(404)
    auditar_accion(bd, request, admin, "cuenta_borrar", objetivo=str(clave),
                   motivo=datos.get("motivo"))
    bd.commit()
    return volver("/cuentas", aviso="cuenta_borrada")


# ------------------------------------------------------------------------- instalaciones


@rutas.get("/instalaciones", response_class=HTMLResponse)
def instalaciones(request: Request, admin: Admin, bd: BD):
    return pagina(request, "instalaciones.html", filas=consultas.instalaciones(bd))


@rutas.post("/instalaciones/{ident}/borrar")
def borrar_instalacion(request: Request, ident: str, admin: Admin, datos: Formulario, bd: BD,
                       ajustes: Ajustes):
    """Supresión de las métricas de quien perdió el token (limitación declarada en S08)."""
    clave = _uuid(ident)
    error = confirmar(bd, ajustes, admin, datos, confirmacion=str(clave)[:8])
    if error:
        return volver("/instalaciones", error=error)
    if not bd.execute(text("DELETE FROM dispositivo WHERE id = :i"), {"i": clave}).rowcount:
        raise HTTPException(404)
    auditar_accion(bd, request, admin, "instalacion_borrar", objetivo=str(clave),
                   motivo=datos.get("motivo"))
    bd.commit()
    return volver("/instalaciones", aviso="instalacion_borrada")


# ----------------------------------------------------------------------------- auditoría


@rutas.get("/auditoria", response_class=HTMLResponse)
def ver_auditoria(request: Request, admin: Admin, bd: BD, accion: str = "", pagina_n: int = 1):
    from plataforma.modelos import ACCIONES_AUDITADAS

    accion = accion if accion in ACCIONES_AUDITADAS else ""
    filas, total = consultas.auditoria(bd, accion or None, pagina_n)
    return pagina(request, "auditoria.html", filas=filas, total=total, accion=accion,
                  acciones=ACCIONES_AUDITADAS, pagina_n=max(pagina_n, 1),
                  por_pagina=consultas.POR_PAGINA)
