# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Rastro Admin: panel de administración de la plataforma (A01–A04, panel_admin.md).

Proceso aparte de la API, con su propio usuario de PostgreSQL (rol admin_gestion). Arranque:
    uvicorn plataforma.admin.app:crear_app --factory
"""
