# Prueba de concepto — detector de vocabulario abierto en Core ML

Proyecto desarrollado como parte del Trabajo de Fin de Estudios del Grado en Ingeniería
Informática de UNIR.

Objetivo: comprobar, antes de la primera entrega, que un detector de vocabulario abierto puede
ejecutarse en iOS con Core ML aceptando el texto de la consulta en tiempo de ejecución.

## Entorno

```bash
cd poc
uv venv --python 3.12 .venv
uv pip install --python .venv/bin/python -r pyproject.toml
cd models   # los pesos se descargan aquí (no se versionan)
../.venv/bin/python ../scripts/01_export_vocab_fijo.py
../.venv/bin/python ../scripts/02_export_texto_dinamico.py
```

## Pruebas

| # | Qué prueba | Resultado (2026-10-23, MacBook Pro M5) |
|---|---|---|
| 1 | YOLO-World v2 S → Core ML con vocabulario fijo (plan B) | OK · 25 MB · exportación 4 s |
| 2 | YOLO-World v2 S → Core ML con el embedding de texto como entrada (plan A) + codificador de texto CLIP ViT-B/32 → Core ML | OK · puntuaciones Core ML ≈ PyTorch · ~5 ms/inferencia en el Mac · coseno codificador = 1,0 |

Resultados detallados en `results/*.json`.

## Pendiente

- Medir en el iPhone 14 Pro Max (A16) y en el iPad Pro (M1), no solo en el Mac.
- Tokenizador BPE de CLIP en Swift, o tabla de embeddings precalculados.
- Traducción de la consulta del español al inglés (CLIP está entrenado en inglés).
- Precisión real con objetos domésticos fotografiados en casa.
