# Localización guiada de objetos por lenguaje natural para personas con discapacidad visual

Proyecto desarrollado como parte del **Trabajo de Fin de Estudios del Grado en Ingeniería
Informática de UNIR** (Universidad Internacional de La Rioja).

Aplicación iOS que permite a una persona ciega pedir por voz cualquier objeto ("¿dónde están mis
gafas?") y la guía hasta él con voz y vibración, avisando de obstáculos. Todo el procesamiento se
ejecuta en el dispositivo: ninguna imagen sale del teléfono.

## Estructura

| Carpeta | Contenido |
|---|---|
| `app/` | **App iOS definitiva**: proyecto XcodeGen + paquete Swift con los módulos de la arquitectura (ver `app/README.md`) |
| `benchmark/` | Comparativa de detectores (YOLO-World, YOLOE-11, YOLOE-26) en precisión y latencia en iPhone, iPad y Mac |
| `datos/coco_lvis/` | Subconjunto de COCO 2017 + LVIS v1 para calibrar y evaluar el detector: script y manifiesto |
| `datos/orbit/` | Conjunto de validación realista a partir de ORBIT (vídeos de personas ciegas): script de descarga selectiva y manifiesto |
| `poc/` | Prueba de concepto (congelada): conversión del detector a Core ML con el texto como entrada y app iOS inicial |
| `servidor/` | Plataforma de experimentación: modelo de datos PostgreSQL, migraciones y API de autenticación (ver `servidor/README.md`); la API de métricas y el despliegue se añaden después |
| `scripts/` | Utilidades del repositorio (comprobación de cabeceras de licencia) |

## Licencia

Copyright (C) 2026 Javier Sigüenza. Trabajo de Fin de Estudios del Grado en Ingeniería Informática
de UNIR.

Este programa es software libre: puede redistribuirlo y/o modificarlo bajo los términos de la
**GNU Affero General Public License versión 3** (AGPL-3.0-only), publicada por la Free Software
Foundation. Se distribuye SIN NINGUNA GARANTÍA. Texto completo en [`LICENSE`](LICENSE).

Se eligió la AGPL-3.0 porque el detector (YOLO-World a través de Ultralytics) está bajo AGPL-3.0 y la
app lo integra; así la licencia del repositorio coincide con la de la obra combinada y cubre también
el servidor, que se usa por red.

## Modelos y datos de terceros

Los pesos de los modelos, los modelos convertidos a Core ML y las imágenes de los datasets **no se
incluyen** en el repositorio: se descargan o generan con los scripts de `poc/scripts/` y `datos/`. Sus licencias
(Ultralytics AGPL-3.0, YOLO-World GPL-3.0, CLIP MIT, COCO/LVIS/ORBIT CC BY 4.0…) están en
[`THIRD_PARTY_LICENSES.md`](THIRD_PARTY_LICENSES.md).
