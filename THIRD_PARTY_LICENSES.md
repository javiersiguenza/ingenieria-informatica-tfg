# Licencias de terceros

Este proyecto (TFG del Grado en Ingeniería Informática de UNIR, autor: Javier Sigüenza) se distribuye
bajo la licencia **GNU AGPL-3.0** (ver [`LICENSE`](LICENSE)). Utiliza los componentes de terceros
siguientes, cada uno con su propia licencia. Licencias comprobadas el 2026-11-11.

**Ningún fichero de pesos, modelo convertido ni imagen de dataset se incluye en este repositorio**:
se descargan o generan con los scripts de `poc/scripts/` y `datos/` y quedan excluidos por `.gitignore`.

## Modelos y librerías de visión

| Componente | Uso | Licencia | Origen |
|---|---|---|---|
| Ultralytics | Exportación de YOLO-World a Core ML | AGPL-3.0 (código y pesos) | https://github.com/ultralytics/ultralytics |
| YOLO-World (AILab-CVC) | Arquitectura y pesos del detector de vocabulario abierto (`yolov8s-worldv2`) | GPL-3.0 | https://github.com/AILab-CVC/YOLO-World |
| CLIP (OpenAI) | Codificador de texto ViT-B/32 y tokenizador | MIT — Copyright (c) 2021 OpenAI | https://github.com/openai/CLIP |
| CLIP (OpenAI) — tabla BPE | `app/Paquetes/BuscaObjetosKit/Sources/Consulta/Recursos/clip_fusiones_bpe.txt`: las 48 894 fusiones de `bpe_simple_vocab_16e6.txt`, copiadas sin cambios por `modelos/generar_tokenizador.py`. `TokenizadorCLIP.swift` es una reimplementación propia del algoritmo de `simple_tokenizer.py` | MIT — Copyright (c) 2021 OpenAI | https://github.com/openai/CLIP |
| coremltools (Apple) | Conversión a Core ML | BSD-3-Clause | https://github.com/apple/coremltools |
| PyTorch / torchvision | Exportación de modelos | BSD-3-Clause | https://github.com/pytorch/pytorch |

### Modelos con licencia de solo investigación (si se usan)

FastVLM y MobileCLIP (Apple) tienen el código bajo licencia de Apple/MIT, pero sus **pesos** están bajo
la *Apple Machine Learning Research Model License* (solo investigación científica no comercial). No
forman parte de este repositorio ni quedan cubiertos por la AGPL-3.0. Afecta al codificador de texto
de la app (MobileCLIP2-B convertido a Core ML por `modelos/exportar_codificador.py`) y a los vectores
del diccionario (`consultas.json`), que por eso no se versionan.

> Apple Machine Learning Research Model is licensed under the Apple Machine Learning Research Model
> License Agreement.

Fuentes: https://github.com/apple/ml-fastvlm · https://github.com/apple/ml-mobileclip

## Datasets (calibración y validación)

| Dataset | Licencia de las anotaciones | Imágenes / vídeos | Origen |
|---|---|---|---|
| COCO 2017 | CC BY 4.0 (COCO Consortium) | Propiedad de sus autores; uso sujeto a los términos de Flickr | https://cocodataset.org/#termsofuse |
| LVIS v1.0 | CC BY 4.0 | Las de COCO (mismos términos) | https://www.lvisdataset.org/dataset |
| ORBIT | CC BY 4.0 | CC BY 4.0 (DOI 10.25383/city.14294597.v3) | https://city.figshare.com/articles/dataset/_/14294597 |
| ORBIT — anotaciones extra (cajas por fotograma) y grupos de objetos | MIT — Copyright (c) Microsoft Corporation | MIT | https://github.com/microsoft/ORBIT-Dataset (`data/`) |

## Servidor (plataforma de métricas)

| Componente | Licencia |
|---|---|
| FastAPI | MIT |
| Starlette | BSD-3-Clause |
| Uvicorn | BSD-3-Clause |
| Pydantic | MIT |
| SQLAlchemy | MIT |
| Alembic | MIT |
| Psycopg 3 (se usa sin modificar, como biblioteca) | LGPL-3.0-only |
| PyJWT | MIT |
| argon2-cffi | MIT |
| PostgreSQL (imagen oficial) | PostgreSQL License |
| Grafana (imagen oficial sin modificar) | AGPL-3.0 |
| Caddy (imagen oficial sin modificar) | Apache-2.0 |
| Python (imagen oficial `python:3.13-slim`) | PSF-2.0 |
| uv (solo para construir la imagen; no queda en ella) | MIT o Apache-2.0 |

Licencias de los paquetes de Python leídas de sus metadatos instalados (`uv.lock`) el 2026-11-12.

## Herramientas

XcodeGen (MIT). Frameworks de Apple (ARKit, Core ML, Vision, Core Haptics, AVFoundation, Speech,
Translation): acuerdo de licencia del SDK de Apple; no se redistribuyen.
