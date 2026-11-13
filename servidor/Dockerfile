# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
#
# Imagen de la plataforma: la API (Uvicorn) y, con otra orden, las migraciones (ver compose.yml).
# Dos etapas: uv instala las dependencias exactas de uv.lock y la imagen final no lleva ni uv ni
# las herramientas de desarrollo (pytest, ruff).
FROM python:3.13-slim AS dependencias
COPY --from=ghcr.io/astral-sh/uv:0.13.5 /uv /usr/local/bin/uv
WORKDIR /app
ENV UV_COMPILE_BYTECODE=1 UV_LINK_MODE=copy UV_PYTHON_DOWNLOADS=never
COPY pyproject.toml uv.lock ./
RUN uv sync --frozen --no-dev --no-install-project

FROM python:3.13-slim
# Usuario sin privilegios: el proceso no puede escribir en el código ni en el sistema.
RUN useradd --system --uid 10001 --no-create-home plataforma
WORKDIR /app
COPY --from=dependencias /app/.venv /app/.venv
COPY alembic.ini ./
COPY migraciones ./migraciones
COPY plataforma ./plataforma
ENV PATH="/app/.venv/bin:$PATH" PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
USER 10001
EXPOSE 8000
# Un único proceso: el límite de peticiones vive en memoria (S02). Detrás de Caddy:
#  --proxy-headers           la IP del cliente sale de X-Forwarded-For, que Caddy sobrescribe;
#  --forwarded-allow-ips '*' se acepta de cualquier origen porque el puerto solo es alcanzable
#                            desde la red interna de Docker (no se publica);
#  --no-access-log           las peticiones, con su IP, se registran en un solo sitio: Caddy;
#  --no-server-header        no se anuncia el servidor.
CMD ["uvicorn", "plataforma.api:crear_app", "--factory", "--host", "0.0.0.0", "--port", "8000", \
     "--proxy-headers", "--forwarded-allow-ips", "*", "--no-access-log", "--no-server-header"]
