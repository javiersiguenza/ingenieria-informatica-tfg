# Localización guiada de objetos por lenguaje natural para personas con discapacidad visual

Proyecto desarrollado como parte del **Trabajo de Fin de Estudios del Grado en Ingeniería
Informática de UNIR** (Universidad Internacional de La Rioja). Autor: Javier Sigüenza.

**Rastro** es una aplicación para iOS con la que una persona ciega pide por voz un objeto («¿dónde
están mis gafas?») y recibe un guiado hasta él con vibración, sonido y voz, con aviso de los
obstáculos cercanos. La detección (un detector de vocabulario abierto y el LiDAR), el reconocimiento
de voz, la traducción y la comprobación con un modelo de visión y lenguaje se ejecutan en el
teléfono: ninguna imagen ni grabación sale de él. Una plataforma de experimentación en un servidor
gestiona las cuentas y recoge, solo si el usuario lo acepta, métricas numéricas de las búsquedas.

## Estructura

| Carpeta | Contenido |
|---|---|
| `app/` | Aplicación iOS: proyecto XcodeGen y paquete Swift con los módulos de la arquitectura ([`app/README.md`](app/README.md)) |
| `modelos/` | Conversión del detector y del codificador de texto a Core ML, diccionario de 145 objetos, calibración de umbrales y comparación de modelos de visión y lenguaje ([`modelos/README.md`](modelos/README.md)) |
| `servidor/` | Plataforma de experimentación: API (FastAPI), PostgreSQL, paneles de Grafana, panel de administración y despliegue ([`servidor/README.md`](servidor/README.md)) |
| `benchmark/` | Comparativa de nueve detectores en precisión y en latencia en iPhone, iPad y Mac |
| `datos/` | Scripts y manifiestos de los subconjuntos de COCO/LVIS y ORBIT usados para calibrar y evaluar (las imágenes no se versionan) |
| `evaluacion/` | Protocolos y análisis de la evaluación: técnica (`v01`), detección (`v02`) y distancia y obstáculos (`v03`) |
| `poc/` | Prueba de concepto inicial (congelada) |
| `scripts/` | Ejecución de todas las pruebas, auditoría de accesibilidad y comprobación de cabeceras |

La estrategia de pruebas está en [`PRUEBAS.md`](PRUEBAS.md).

## Cómo reproducirlo

Requisitos: un Mac con Xcode 16 o posterior, XcodeGen, Python 3.12 con `uv` y Docker; para usar la
app, un iPhone o iPad con LiDAR e iOS 18 o posterior.

```bash
cd poc && uv venv --python 3.12 .venv && uv pip install --python .venv/bin/python -r pyproject.toml
```

1. **Datos** (opcional, solo para calibrar y evaluar): `datos/coco_lvis/preparar_coco_lvis.py` y
   `datos/orbit/preparar_orbit.py` descargan las imágenes necesarias.
2. **Modelos**: los scripts de `modelos/` descargan los pesos, los convierten a Core ML y los copian
   a la app (orden de ejecución en `modelos/README.md`).
3. **Aplicación**: `cd app && xcodegen generate`, abrir el proyecto en Xcode y ejecutarlo en el
   dispositivo con una cuenta gratuita de Apple.
4. **Plataforma**: `docker compose -f servidor/compose.yml up -d` la levanta entera en local
   (variables en `servidor/README.md`).
5. **Pruebas**: `scripts/ejecutar_pruebas.sh`.

## Licencia

Copyright (C) 2026 Javier Sigüenza. Trabajo de Fin de Estudios del Grado en Ingeniería Informática
de UNIR.

Este programa es software libre: puede redistribuirlo y/o modificarlo bajo los términos de la
**GNU Affero General Public License versión 3** (AGPL-3.0-only), publicada por la Free Software
Foundation. Se distribuye SIN NINGUNA GARANTÍA. Texto completo en [`LICENSE`](LICENSE).

Se eligió la AGPL-3.0 porque el detector (YOLOE-26, de Ultralytics) está bajo AGPL-3.0 y la
aplicación lo integra; así la licencia del repositorio coincide con la de la obra combinada y cubre
también el servidor, que se usa por red.

## Modelos y datos de terceros

Los pesos de los modelos, los modelos convertidos a Core ML y las imágenes de los conjuntos de datos
**no se incluyen** en el repositorio: se descargan o se generan con los scripts de `modelos/` y
`datos/`. Los pesos de MobileCLIP2 y de FastVLM tienen una licencia de Apple que solo permite la
investigación no comercial. Todas las licencias están en
[`THIRD_PARTY_LICENSES.md`](THIRD_PARTY_LICENSES.md).
