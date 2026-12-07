# Licencias de terceros

Este proyecto (TFG del Grado en Ingeniería Informática de UNIR, autor: Javier Sigüenza) se distribuye
bajo la licencia **GNU AGPL-3.0** (ver [`LICENSE`](LICENSE)). Utiliza los componentes de terceros
siguientes, cada uno con su propia licencia. Licencias comprobadas el 2026-11-11.

**Ningún fichero de pesos, modelo convertido ni imagen de dataset se incluye en este repositorio**:
se descargan o generan con los scripts de `poc/scripts/` y `datos/` y quedan excluidos por `.gitignore`.

## Modelos y librerías de visión

| Componente | Uso | Licencia | Origen |
|---|---|---|---|
| Ultralytics | Exportación de los detectores a Core ML | AGPL-3.0 (código y pesos) | https://github.com/ultralytics/ultralytics |
| YOLOE-26 L (Ultralytics; YOLOE: Wang et al., 2025) | **Detector de la app** (`modelos/exportar_detector.py`), comprimido a 8 bits; también YOLOE-11 y YOLOE-26 S/M en la comparativa de `benchmark/` | AGPL-3.0 (código y pesos de Ultralytics) | https://github.com/ultralytics/ultralytics · https://github.com/THU-MIG/yoloe |
| YOLO-World (AILab-CVC) | Detector de la prueba de concepto (`yolov8s-worldv2`) y de la comparativa de `benchmark/`; la app ya no lo usa | GPL-3.0 | https://github.com/AILab-CVC/YOLO-World |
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

## Ruta lenta: modelo de visión y lenguaje en el iPhone (D14)

Bibliotecas que la app enlaza (paquetes Swift en versiones fijas, `Package.resolved`) y que se usan
sin modificar:

| Componente | Uso | Licencia | Origen |
|---|---|---|---|
| MLX Swift 0.33.0 (Apple) | Cálculo en la GPU del iPhone | MIT | https://github.com/ml-explore/mlx-swift |
| MLX Swift LM 3.33.0 (Apple) | Arquitecturas SmolVLM2 y FastVLM, preprocesado de imagen y generación (`MLXVLM`, `MLXLMCommon`) | MIT | https://github.com/ml-explore/mlx-swift-lm |
| swift-transformers 1.4.0 (Hugging Face) | Tokenizador (`Tokenizers`) | Apache-2.0 | https://github.com/huggingface/swift-transformers |
| Dependencias de los anteriores: swift-jinja, swift-huggingface (Hugging Face); swift-collections, swift-numerics, swift-crypto, swift-asn1 (Apple); swift-syntax (Swift); EventSource (Mattt); yyjson | Plantillas de chat, utilidades | Apache-2.0 (Hugging Face, Apple, Swift) · MIT (EventSource, yyjson) | ver `Package.resolved` |
| mlx-vlm 0.8.0 (Prince Canuma) | Solo en el Mac: evaluación y cuantización (`modelos/vlm/`) | MIT | https://github.com/Blaizzy/mlx-vlm |

Modelos evaluados (los pesos no están en el repositorio; los descarga `modelos/vlm/preparar_vlm.py`):

| Modelo | Licencia de los pesos | Origen |
|---|---|---|
| SmolVLM2-256M y SmolVLM2-500M Video Instruct (Hugging Face), conversión MLX | Apache-2.0 | https://huggingface.co/mlx-community/SmolVLM2-500M-Video-Instruct-mlx |
| FastVLM-0.5B (Apple), conversión MLX | Apple Machine Learning Research Model License (solo investigación no comercial) | https://huggingface.co/mlx-community/FastVLM-0.5B-bf16 |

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
| Jinja2 (plantillas del panel de administración) | BSD-3-Clause |
| cryptography (cifrado del segundo factor del panel) | Apache-2.0 o BSD-3-Clause |
| PostgreSQL (imagen oficial) | PostgreSQL License |
| Grafana (imagen oficial sin modificar) | AGPL-3.0 |
| Caddy (imagen oficial sin modificar) | Apache-2.0 |
| Loki (imagen oficial sin modificar) | AGPL-3.0 |
| Grafana Alloy (imagen oficial sin modificar) | Apache-2.0 |
| Python (imagen oficial `python:3.13-slim`) | PSF-2.0 |
| uv (solo para construir la imagen; no queda en ella) | MIT o Apache-2.0 |

Licencias de los paquetes de Python leídas de sus metadatos instalados (`uv.lock`) el 2026-11-12.

## Herramientas

XcodeGen (MIT). Frameworks de Apple (ARKit, Core ML, Vision, Core Haptics, AVFoundation, Speech,
Translation): acuerdo de licencia del SDK de Apple; no se redistribuyen.
