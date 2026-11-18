# /// script
# requires-python = ">=3.11,<3.14"
# dependencies = ["mlx-vlm==0.8.0"]
# ///
# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""D14 — Cuantiza el modelo de visión y lenguaje elegido y lo deja dentro de la app.

1. `convertir`: descarga el modelo de Hugging Face (MLX, bf16) y lo cuantiza a 8 o 4 bits con
   mlx-vlm en modelos/vlm/pesos/<nombre>/ (no se versiona: los pesos no van al repositorio).
   Con --bits 16 se copia tal cual.
2. `app`: copia esa carpeta a app/BuscaObjetos/Generado/VLM/ (no se versiona) con un nombre.txt
   que la app muestra en el diagnóstico. Xcode la empaqueta como carpeta (project.yml).

La precisión de la versión cuantizada se mide con evaluar_vlm.py --modelo modelos/vlm/pesos/<nombre>.

Uso:
  uv run modelos/vlm/preparar_vlm.py convertir --modelo mlx-community/SmolVLM2-500M-Video-Instruct-mlx \\
      --bits 8 --nombre smolvlm2-500m-8bit
  uv run modelos/vlm/preparar_vlm.py app --nombre smolvlm2-500m-8bit
"""

from __future__ import annotations

import argparse
import shutil
from pathlib import Path

DIR = Path(__file__).resolve().parent
RAIZ = DIR.parent.parent
PESOS = DIR / "pesos"
DESTINO = RAIZ / "app" / "BuscaObjetos" / "Generado" / "VLM"
# Lo que necesita MLX Swift: configuración, pesos, tokenizador, plantilla de chat y preprocesado.
# Fuera: código Python del repositorio original, estado de entrenamiento y README.
EXTENSIONES = {".json", ".safetensors", ".txt", ".jinja", ".model"}


def tamano_mb(carpeta: Path) -> float:
    return sum(f.stat().st_size for f in carpeta.rglob("*") if f.is_file()) / 1e6


def convertir(modelo: str, bits: int, nombre: str) -> None:
    salida = PESOS / nombre
    if salida.exists():
        shutil.rmtree(salida)
    PESOS.mkdir(parents=True, exist_ok=True)
    if bits == 16:
        from huggingface_hub import snapshot_download
        shutil.copytree(snapshot_download(modelo), salida)
    else:
        from mlx_vlm import convert
        # dtype: lo que no se cuantiza (p. ej. el codificador de imagen de SmolVLM2, que mlx-vlm
        # guarda en float32) queda en bfloat16, como en el modelo original.
        convert(modelo, mlx_path=str(salida), quantize=True, q_bits=bits, q_group_size=64, dtype="bfloat16")
    print(f"{modelo} → {salida.relative_to(RAIZ)} ({tamano_mb(salida):.0f} MB)")


def app(nombre: str) -> None:
    origen = PESOS / nombre
    if not (origen / "config.json").exists():
        raise SystemExit(f"No existe {origen.relative_to(RAIZ)}: ejecuta antes «convertir»")
    if DESTINO.exists():
        shutil.rmtree(DESTINO)
    DESTINO.mkdir(parents=True)
    for f in sorted(origen.iterdir()):
        if f.is_file() and f.suffix in EXTENSIONES and f.name != "README.md" and "trainer_state" not in f.name:
            shutil.copy2(f, DESTINO / f.name)
    (DESTINO / "nombre.txt").write_text(nombre + "\n")
    print(f"{origen.relative_to(RAIZ)} → {DESTINO.relative_to(RAIZ)} ({tamano_mb(DESTINO):.0f} MB): "
          + ", ".join(sorted(p.name for p in DESTINO.iterdir())))


def main() -> None:
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="orden", required=True)
    c = sub.add_parser("convertir")
    c.add_argument("--modelo", required=True)
    c.add_argument("--bits", type=int, choices=[4, 8, 16], default=8)
    c.add_argument("--nombre", required=True)
    a = sub.add_parser("app")
    a.add_argument("--nombre", required=True)
    args = parser.parse_args()
    if args.orden == "convertir":
        convertir(args.modelo, args.bits, args.nombre)
    else:
        app(args.nombre)


if __name__ == "__main__":
    main()
