# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""D07 — Copia los nombres del diccionario (sin vectores) para las pruebas del extractor de voz.

consultas.json no se versiona (sus vectores salen de pesos apple-amlr); las pruebas de Swift del
ExtractorDeObjetoES solo necesitan id, nombres en español (con los plurales generados por D03) e
inglés. Reejecutar después de generar_diccionario.py si cambia objetos.csv.

Uso: python3 modelos/diccionario/exportar_vocabulario.py
"""

import json
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[2]
ORIGEN = RAIZ / "app/BuscaObjetos/Generado/consultas.json"
DESTINO = RAIZ / "app/Paquetes/BuscaObjetosKit/Tests/ConsultaTests/Recursos/vocabulario_es.json"


def main() -> None:
    entradas = json.loads(ORIGEN.read_text(encoding="utf-8"))
    vocabulario = [{"id": e["id"], "es": e["es"], "en": e["en"]} for e in entradas]
    DESTINO.write_text(json.dumps(vocabulario, ensure_ascii=False, indent=0) + "\n", encoding="utf-8")
    print(f"{len(vocabulario)} objetos, {sum(len(e['es']) for e in vocabulario)} nombres → {DESTINO.relative_to(RAIZ)}")


if __name__ == "__main__":
    main()
