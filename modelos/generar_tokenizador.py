# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""D05 — Recursos del tokenizador CLIP en Swift: tabla de fusiones BPE y casos de prueba.

1. Copia las 48 894 fusiones BPE que usa CLIP (bpe_simple_vocab_16e6.txt de OpenAI, licencia MIT)
   a app/Paquetes/BuscaObjetosKit/Sources/Consulta/Recursos/clip_fusiones_bpe.txt. Es lo único que
   necesita TokenizadorCLIP.swift: el vocabulario (49 408 tokens) se reconstruye a partir de ellas.
2. Escribe Tests/ConsultaTests/Recursos/tokens_clip.json con los tokens que da el tokenizador de
   referencia (`clip.tokenize` del paquete que usa Ultralytics, el mismo que alimenta al codificador)
   para las frases del diccionario y casos difíciles. Las pruebas de Swift exigen igualdad exacta.

Uso: poc/.venv/bin/python modelos/generar_tokenizador.py
"""

from __future__ import annotations

import gzip
import json
import sys
from pathlib import Path

import clip
from clip.simple_tokenizer import default_bpe

DIR = Path(__file__).resolve().parent
RAIZ = DIR.parent
sys.path.insert(0, str(DIR))
from exportar_codificador import frases_prueba  # noqa: E402

PAQUETE = RAIZ / "app" / "Paquetes" / "BuscaObjetosKit"
FUSIONES = PAQUETE / "Sources" / "Consulta" / "Recursos" / "clip_fusiones_bpe.txt"
CASOS = PAQUETE / "Tests" / "ConsultaTests" / "Recursos" / "tokens_clip.json"
N_FUSIONES = 49152 - 256 - 2  # las mismas líneas que lee SimpleTokenizer: merges[1 : 48895]

DIFICILES = [
    "Black Glasses", "  red   mug  ", "rubik's cube", "rubik’s cube", "“quoted” remote", "don't",
    "3d glasses", "iPhone 14 Pro Max", "AirPods", "usb-c cable", "salt & pepper", "salt &amp; pepper",
    "café mug", "naïve façade", "glasses!!!", "a/c remote", "keys, wallet and phone", "½ cup",
    "pill-box", "tv\tremote\ncontrol", "ﬁsh tank", "Ｆｕｌｌｗｉｄｔｈ mug", "日本の箸", "emoji 🔑 keys",
    "x" * 300, " ".join(["word"] * 100), "",
]


def main() -> None:
    lineas = gzip.open(default_bpe()).read().decode("utf-8").split("\n")
    fusiones = lineas[1:N_FUSIONES + 1]
    assert len(fusiones) == N_FUSIONES and all(len(f.split()) == 2 for f in fusiones)
    FUSIONES.parent.mkdir(parents=True, exist_ok=True)
    # Sin cabecera: hay fusiones que empiezan por «#». Origen y licencia en THIRD_PARTY_LICENSES.md.
    FUSIONES.write_text("\n".join(fusiones) + "\n", encoding="utf-8")

    textos = [t for grupo in frases_prueba().values() for t in grupo] + DIFICILES
    casos = []
    for texto in textos:
        fila = clip.tokenize([texto], truncate=True)[0].tolist()
        fin = fila.index(49407) + 1  # se guardan sin el relleno de ceros
        casos.append({"texto": texto, "tokens": fila[:fin]})
    CASOS.parent.mkdir(parents=True, exist_ok=True)
    CASOS.write_text(json.dumps(casos, ensure_ascii=False, indent=0))
    print(f"{len(fusiones)} fusiones -> {FUSIONES.relative_to(RAIZ)} ({FUSIONES.stat().st_size / 1024:.0f} KB)")
    print(f"{len(casos)} casos -> {CASOS.relative_to(RAIZ)}")


if __name__ == "__main__":
    main()
