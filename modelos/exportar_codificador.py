# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""D05 — Exporta el codificador de texto de la app (MobileCLIP2-B + RepRTA de YOLOE-26 L) a Core ML.

Es el respaldo del diccionario (AD-04): cuando el objeto pedido no está en consultas.json, la app
tokeniza el texto en inglés en Swift (tokenizador BPE de CLIP) y este modelo devuelve el mismo vector
que `get_text_pe` de Ultralytics, el que entra al detector:

  tokens (1, 77) int32 → MobileCLIP2-B (TorchScript, ya normaliza) → RepRTA (cabeza de YOLOE) → L2

En el iPhone se ejecuta en CPU + GPU: el Neural Engine del A16 da vectores erróneos con este modelo
(coseno 0,12–0,15, medido en el dispositivo); en CPU y GPU, 0,9998.

Entrada «tokens» (1, 77) int32; salida «vector» (1, 512). Variantes, como en D02 (solo pesos):

  fp16   referencia
  pal8   paletización k-means a 8 bits por tensor (la elegida para el detector)
  lin8   cuantización lineal simétrica int8 por canal
  pal6   paletización k-means a 6 bits por tensor

Criterio de aceptación (RF-02, arquitectura.md §5): coseno ≥ 0,98 con el vector de PyTorch FP32 en
todas las frases de prueba (`frases_prueba()`): las formulaciones de los 145 objetos del diccionario,
objetos fuera del diccionario y descripciones con atributos («black glasses»).

Salida: modelos/coreml/codificador-<variante>.mlpackage (no se versiona: pesos apple-amlr) y
modelos/resultados/codificador.json con tamaño, cosenos y tiempo en el Mac.

Uso (desde la raíz del repo, donde está mobileclip2_b.ts):
  poc/.venv/bin/python modelos/exportar_codificador.py [--variantes fp16 pal8 ...]
"""

from __future__ import annotations

import argparse
import json
import shutil
import sys
import time
from pathlib import Path

import coremltools as ct
import coremltools.optimize.coreml as cto
import numpy as np
import torch

DIR = Path(__file__).resolve().parent
RAIZ = DIR.parent
sys.path.insert(0, str(RAIZ / "benchmark"))
sys.path.insert(0, str(DIR / "diccionario"))
from precision_coco_lvis import cargar_modelo  # noqa: E402
import diccionario  # noqa: E402

SALIDA = DIR / "coreml"
RESULTADOS = DIR / "resultados"
LONGITUD = 77  # contexto del tokenizador de CLIP
FIN = 49407  # token <|endoftext|>
UMBRAL_COSENO = 0.98

VARIANTES = {
    "fp16": None,
    "pal8": cto.OpPalettizerConfig(mode="kmeans", nbits=8, granularity="per_tensor"),
    "lin8": cto.OpLinearQuantizerConfig(mode="linear_symmetric", dtype="int8", granularity="per_channel"),
    "pal6": cto.OpPalettizerConfig(mode="kmeans", nbits=6, granularity="per_tensor"),
}

# Objetos que no están en el diccionario (la razón de ser del codificador) y descripciones con
# atributos (RF-15). Escritas a mano; no se usan para decidir nada salvo el criterio de coseno.
FUERA_DEL_DICCIONARIO = [
    "stapler", "harmonica", "rubik's cube", "tape measure", "screwdriver", "hairbrush", "nail clipper",
    "pill organizer", "hearing aid case", "braille display", "guitar pick", "dog leash", "baby bottle",
    "measuring cup", "corkscrew", "flashlight", "usb stick", "sd card", "board game", "yoga mat",
]
CON_ATRIBUTOS = [
    "black glasses", "red mug", "blue umbrella", "my brown leather wallet", "white earphones case",
    "small silver key", "green water bottle", "striped scarf", "pink phone with a cracked screen",
    "the tv remote", "an orange pill bottle", "grey hoodie", "yellow rubber duck", "wooden spoon",
    "black-framed reading glasses", "car keys with a red keychain",
]


def frases_prueba() -> dict[str, list[str]]:
    en = sorted({t for o in diccionario.cargar() for t in o.en})
    return {"diccionario": en, "fuera_del_diccionario": FUERA_DEL_DICCIONARIO, "con_atributos": CON_ATRIBUTOS}


class Codificador(torch.nn.Module):
    """MobileCLIP2-B (TorchScript de Ultralytics) + RepRTA + normalización: lo mismo que get_text_pe."""

    def __init__(self, red_yoloe):
        super().__init__()
        self.clip = red_yoloe.clip_model.encoder
        self.reprta = red_yoloe.model[-1].reprta

    def forward(self, tokens: torch.Tensor) -> torch.Tensor:
        f = self.clip(tokens.long())
        return torch.nn.functional.normalize(self.reprta(f), dim=-1)


def referencia():
    """Modelo de Ultralytics y función texto → vector (PyTorch FP32), con el CLIP ya cargado."""
    modelo, _ = cargar_modelo("yoloe-26l")
    red = modelo.model.float().eval()
    red.get_text_pe(["warm up"], cache_clip_model=True)  # carga red.clip_model

    def vector(textos: list[str]) -> np.ndarray:
        with torch.no_grad():
            return red.get_text_pe(textos, cache_clip_model=True).float().numpy().reshape(len(textos), -1)

    return red, vector


def tokenizar(red, textos: list[str]) -> np.ndarray:
    return red.clip_model.tokenize(textos).cpu().numpy().astype(np.int32)


def convertir_fp16(red) -> ct.models.MLModel:
    envoltorio = Codificador(red).eval()
    ejemplo = torch.from_numpy(tokenizar(red, ["a photo of a mug"]))
    with torch.no_grad():
        traza = torch.jit.trace(envoltorio, ejemplo, strict=False, check_trace=False)
    programa = ct.convert(
        traza,
        inputs=[ct.TensorType(name="tokens", shape=(1, LONGITUD), dtype=np.int32)],
        outputs=[ct.TensorType(name="vector")],
        minimum_deployment_target=ct.target.iOS18,
        convert_to="milinternal",
    )
    corregir_argmax(programa)
    return ct.convert(programa, minimum_deployment_target=ct.target.iOS18,
                      compute_precision=ct.precision.FLOAT16)


def corregir_argmax(programa) -> None:
    """CLIP toma el vector del token de fin con argmax(tokens): el de fin (49407) es el id más alto.
    Si ese argmax se calcula en FP16, 49406 (inicio) y 49407 (fin) valen lo mismo (FP16 solo representa
    enteros exactos hasta 2048) y devolvería la posición 0. Se sustituye por argmax(tokens == 49407),
    que solo vale 0 o 1 y es exacto en cualquier precisión. Es una precaución: no resolvió por sí sola
    el fallo del Neural Engine del A16 (coseno 0,12), que se evita ejecutando el codificador en
    CPU + GPU (CodificadorMobileCLIP.swift)."""
    from coremltools.converters.mil import Builder as mb
    from coremltools.converters.mil.mil.scope import ScopeInfo, ScopeSource

    funcion = programa.functions["main"]
    tokens = funcion.inputs["tokens"]
    argmaxes = [op for op in funcion.find_ops(op_type="reduce_argmax") if op.x is tokens]
    assert len(argmaxes) == 1, f"se esperaba un argmax sobre los tokens y hay {len(argmaxes)}"
    viejo = argmaxes[0]
    ambitos = [ScopeInfo(source=ScopeSource.TORCHSCRIPT_MODULE_TYPE, data=["corregir_argmax"]),
               ScopeInfo(source=ScopeSource.TORCHSCRIPT_MODULE_NAME, data=["corregir_argmax"])]
    with funcion, mb.scope(*ambitos):
        es_fin = mb.equal(x=tokens, y=np.int32(FIN), before_op=viejo)
        marca = mb.cast(x=es_fin, dtype="int32", before_op=viejo)
        nuevo = mb.reduce_argmax(x=marca, axis=viejo.axis.val, keep_dims=viejo.keep_dims.val,
                                 output_dtype=viejo.output_dtype.val, before_op=viejo)
        viejo.enclosing_block.replace_uses_of_var_after_op(anchor_op=nuevo.op, old_var=viejo.outputs[0], new_var=nuevo)
        viejo.enclosing_block.remove_ops([viejo])


def comprimir(base: ct.models.MLModel, variante: str) -> ct.models.MLModel:
    config = VARIANTES[variante]
    if config is None:
        return base
    # La máscara causal de la atención es una constante con -inf: k-means no la admite y no es un
    # peso, así que se deja sin comprimir (igual que cualquier constante no finita).
    excluir = {op.name: None for f in base._mil_program.functions.values() for op in f.find_ops(op_type="const")
               if op.outputs[0].val is not None and np.issubdtype(np.asarray(op.outputs[0].val).dtype, np.floating)
               and not np.all(np.isfinite(np.asarray(op.outputs[0].val, dtype=np.float64)))}
    opt = cto.OptimizationConfig(global_config=config, op_name_configs=excluir)
    if isinstance(config, cto.OpPalettizerConfig):
        return cto.palettize_weights(base, opt)
    return cto.linear_quantize_weights(base, opt)


def tamano_mb(ruta: Path) -> float:
    return round(sum(f.stat().st_size for f in ruta.rglob("*") if f.is_file()) / 1e6, 1)


def comprobar(ruta: Path, red, vector_ref, frases: dict[str, list[str]], unidades) -> dict:
    modelo = ct.models.MLModel(str(ruta), compute_units=unidades)
    por_grupo, peores = {}, []
    tiempos = []
    for grupo, textos in frases.items():
        ref = vector_ref(textos)
        tokens = tokenizar(red, textos)
        cos = []
        for i, texto in enumerate(textos):
            t0 = time.perf_counter()
            v = modelo.predict({"tokens": tokens[i:i + 1]})["vector"].reshape(-1)
            tiempos.append(time.perf_counter() - t0)
            c = float(np.dot(v, ref[i]) / (np.linalg.norm(v) * np.linalg.norm(ref[i])))
            cos.append(c)
            peores.append((c, texto))
        por_grupo[grupo] = {"frases": len(textos), "coseno_min": round(min(cos), 5),
                            "coseno_medio": round(float(np.mean(cos)), 5)}
    peores.sort()
    minimo = min(g["coseno_min"] for g in por_grupo.values())
    return {"coseno_min": minimo, "cumple": minimo >= UMBRAL_COSENO, "grupos": por_grupo,
            "peores": [{"texto": t, "coseno": round(c, 5)} for c, t in peores[:5]],
            "mac_ms_mediana": round(float(np.median(tiempos[5:])) * 1000, 2)}


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--variantes", nargs="+", default=list(VARIANTES))
    args = parser.parse_args()
    SALIDA.mkdir(exist_ok=True)
    RESULTADOS.mkdir(exist_ok=True)

    red, vector_ref = referencia()
    frases = frases_prueba()
    print("Frases de prueba:", {g: len(t) for g, t in frases.items()})

    t0 = time.time()
    base = convertir_fp16(red)
    print(f"Convertido a Core ML FP16 en {time.time() - t0:.0f} s")

    ruta_json = RESULTADOS / "codificador.json"
    resultados = json.loads(ruta_json.read_text()) if ruta_json.exists() else {}
    resultados["umbral_coseno"] = UMBRAL_COSENO
    resultados["frases"] = {g: len(t) for g, t in frases.items()}
    for variante in args.variantes:
        t0 = time.time()
        modelo = comprimir(base, variante)
        ruta = SALIDA / f"codificador-{variante}.mlpackage"
        if ruta.exists():
            shutil.rmtree(ruta)
        modelo.save(str(ruta))
        segundos = round(time.time() - t0, 1)
        r = {"fichero": ruta.name, "tamano_mb": tamano_mb(ruta), "segundos_exportacion": segundos}
        # CPU: el resultado de referencia; ALL: lo que hará el iPhone (Neural Engine en FP16).
        r["cpu"] = comprobar(ruta, red, vector_ref, frases, ct.ComputeUnit.CPU_ONLY)
        r["all"] = comprobar(ruta, red, vector_ref, frases, ct.ComputeUnit.ALL)
        resultados.setdefault("variantes", {})[variante] = r
        print(f"{variante:5s} {r['tamano_mb']:6.1f} MB  coseno mín CPU {r['cpu']['coseno_min']:.4f} "
              f"ALL {r['all']['coseno_min']:.4f}  ({r['all']['mac_ms_mediana']} ms en el Mac)  "
              f"peor: {r['all']['peores'][0]}", flush=True)
        ruta_json.write_text(json.dumps(resultados, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
