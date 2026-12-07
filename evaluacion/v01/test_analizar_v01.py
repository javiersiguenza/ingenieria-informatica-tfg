# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Pruebas del análisis de V01 con datos calculados a mano y con el lote de contrato de la app."""
import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import analizar_v01 as a  # noqa: E402

RAIZ = Path(__file__).resolve().parents[2]


def busqueda(p50, p95, n=100, fps=25.0, duracion=20000):
    etapa = {"etapa": "total", "n": n, "media_ms": p50, "p50_ms": p50, "p95_ms": p95, "max_ms": p95 + 10}
    return {"id": f"{p50}-{p95}-{n}", "inicio": "2026-12-01T10:00:00Z", "duracion_ms": duracion, "fps_medio": fps,
            "eventos": [{"tipo": "latencia", "t_ms": duracion, "datos": etapa}]}


def informe(fps, bateria, enchufado=False, termico=None):
    muestras = [{"segundo": 0, "estado_termico": "nominal", "bateria": bateria[0], "enchufado": enchufado,
                 "memoria_mb": 300.0}]
    for i, f in enumerate(fps, start=1):
        muestras.append({"segundo": i * 60, "estado_termico": (termico or ["nominal"] * len(fps))[i - 1],
                         "bateria": bateria[0] + (bateria[1] - bateria[0]) * i / len(fps), "enchufado": enchufado,
                         "memoria_mb": 300.0 + i, "fps": f, "total_p50_ms": 80.0, "total_p95_ms": 100.0 + i})
    return {"inicio": "2026-12-01T10:00:00Z", "dispositivo": "iPhone15,3", "sistema": "27.0", "version_app": "1.0 (1)",
            "objeto": "ratón", "segundos_por_tramo": 60, "muestras": muestras}


class Etapas(unittest.TestCase):
    def test_mediana_de_medianas_y_peor_p95(self):
        r = a.resumen_de_etapas([busqueda(80, 100), busqueda(90, 150), busqueda(70, 120)])["total"]
        self.assertEqual((r["busquedas"], r["n"], r["p50"], r["p95_peor"], r["maximo"]), (3, 300, 80, 150, 160))

    def test_una_busqueda_con_pocos_fotogramas_no_cuenta(self):
        r = a.resumen_de_etapas([busqueda(80, 100), busqueda(500, 900, n=5)])["total"]
        self.assertEqual((r["busquedas"], r["p95_peor"]), (1, 100))

    def test_lee_el_lote_que_genera_la_app(self):
        lote = json.loads((RAIZ / "servidor/tests/contrato/lote_de_la_app.json").read_text(encoding="utf-8"))
        etapas = a.resumen_de_etapas(lote["sesiones"])
        self.assertEqual(etapas["preparacion"]["n"], 25)
        self.assertIn("obstaculos", etapas)
        self.assertNotIn("total", etapas)  # 25 fotogramas: por debajo del mínimo para dar percentiles

    def test_el_informe_dice_si_se_cumple_el_requisito(self):
        self.assertIn("**se cumple**", a.informe_md([busqueda(80, 150)], [], None))
        self.assertIn("**NO se cumple**", a.informe_md([busqueda(80, 250)], [], None))


class Resistencia(unittest.TestCase):
    def test_bateria_caida_y_estado_termico(self):
        r = a.resumen_de_resistencia(informe([30, 30, 28, 26, 24, 24], (0.80, 0.77),
                                             termico=["nominal", "fair", "fair", "serious", "fair", "fair"]))
        self.assertAlmostEqual(r["bateria_por_hora"], 30.0)  # 3 puntos en 6 minutos
        self.assertAlmostEqual(r["fps_final_inicial"], 0.8)
        self.assertEqual((r["peor_termico"], r["total_p95_peor"], r["fps_minimo"]), ("serious", 106.0, 24))

    def test_enchufado_no_hay_consumo(self):
        r = a.resumen_de_resistencia(informe([30, 30, 30], (1.0, 1.0), enchufado=True))
        self.assertIsNone(r["bateria_por_hora"])
        self.assertIn("enchufado", a.informe_md([], [informe([30, 30, 30], (1.0, 1.0), enchufado=True)], None))


class Ficheros(unittest.TestCase):
    def test_no_repite_busquedas_exportadas_dos_veces(self):
        import tempfile
        with tempfile.TemporaryDirectory() as d:
            for nombre in ("a.json", "b.json"):
                Path(d, nombre).write_text(json.dumps({"formato": 1, "sesiones": [busqueda(80, 100)]}))
            Path(d, "r.json").write_text(json.dumps(informe([30, 30, 30], (0.9, 0.89))))
            busquedas, informes = a.clasificar(sorted(Path(d).glob("*.json")))
        self.assertEqual((len(busquedas), len(informes)), (1, 1))


if __name__ == "__main__":
    unittest.main()
