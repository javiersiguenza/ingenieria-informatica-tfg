# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Pruebas del análisis de V03 con medidas calculadas a mano y con las plantillas sin rellenar."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import analizar_v03 as a  # noqa: E402

AQUI = Path(__file__).parent


def fila_d(real, app, lado="delante", dicho="delante"):
    return {"distancia_real_m": real, "distancia_app_m": app, "lado_real": lado, "direccion_app": dicho}


class Distancia(unittest.TestCase):
    def test_tolerancia_de_cinco_centimetros_o_diez_por_ciento(self):
        self.assertTrue(a.dentro_de_tolerancia(0.3, 0.35))   # 5 cm
        self.assertFalse(a.dentro_de_tolerancia(0.3, 0.36))
        self.assertTrue(a.dentro_de_tolerancia(3.0, 3.3))    # 10 %
        self.assertFalse(a.dentro_de_tolerancia(3.0, 3.31))

    def test_errores_por_tramo_y_direccion(self):
        r = a.distancia([fila_d("0,5", "0,52"), fila_d("0,5", "0,46", "izquierda", "izquierda"),
                         fila_d("1", "1,2", "derecha", "delante"), fila_d("3", "2,9"), fila_d("2", "", "derecha", "")])
        self.assertEqual((r["n"], r["localizadas"], r["n_direccion"]), (5, 4, 4))
        self.assertAlmostEqual(r["en_tolerancia"], 3 / 4)
        self.assertAlmostEqual(r["direccion_correcta"], 3 / 4)
        self.assertAlmostEqual(r["error_maximo"], 0.2)
        tramos = {t["tramo"]: t for t in r["por_tramo"]}
        self.assertAlmostEqual(tramos[(0.3, 1.0)]["error_medio"], 0.03)
        self.assertAlmostEqual(tramos[(0.3, 1.0)]["sesgo"], -0.01)
        self.assertEqual(tramos[(2.0, 3.0)]["n"], 1)  # el extremo de 3 m entra en el último tramo

    def test_la_plantilla_sin_rellenar_no_da_resultados(self):
        r = a.distancia(a.leer(AQUI / "plantillas" / "distancia.csv"))
        self.assertEqual((r["n"], r["localizadas"]), (30, 0))
        self.assertIsNone(r["en_tolerancia"])


class Ancla(unittest.TestCase):
    def test_duracion_del_ancla_y_del_destello(self):
        filas = [{"tipo": "sostenido", "segundos": s, "direccion_correcta": d} for s, d in (("15", "si"), ("14,5", "sí"), ("9", "no"))]
        filas += [{"tipo": "destello", "segundos": s, "direccion_correcta": ""} for s in ("3", "0", "2,5")]
        r = a.ancla(filas)
        self.assertEqual((r["sostenido_minimo"], r["sostenido_mediana"]), (9, 14.5))
        self.assertEqual((r["destello_maximo"], r["destello_mediana"]), (3, 2.5))
        self.assertAlmostEqual(r["direccion_correcta"], 2 / 3)
        self.assertIn("NO se cumple", a.informe(None, r, None))


class Obstaculos(unittest.TestCase):
    def filas(self):
        f = []
        for i, (pre, pel) in enumerate((("0,95", "0,48"), ("1,02", "0,5"), ("", "0,45"), ("", "")), 1):
            f.append({"prueba": f"avance {i}", "aviso": "precaucion", "distancia_real_m": pre, "resultado_app": ""})
            f.append({"prueba": f"avance {i}", "aviso": "peligro", "distancia_real_m": pel, "resultado_app": ""})
        for i, r in enumerate(("desconocido", "peligro", "desconocido"), 1):
            f.append({"prueba": f"tapada {i}", "aviso": "fallo_seguro", "distancia_real_m": "", "resultado_app": r})
        return f

    def test_avisos_y_fallo_seguro(self):
        r = a.obstaculos(self.filas())
        self.assertEqual((r["precaucion"]["n"], r["precaucion"]["sonaron"], r["peligro"]["sonaron"]), (4, 2, 3))
        self.assertAlmostEqual(r["precaucion"]["media"], 0.985)
        self.assertEqual((r["avances"], r["avances_avisados"]), (4, 3))
        self.assertEqual((r["fallo_seguro"], r["camino_libre"]), (3, 0))
        texto = a.informe(None, None, r)
        self.assertIn("3 de 4", texto)
        self.assertIn("Criterio 0 casos: **se cumple**", texto)

    def test_un_camino_libre_incumple_el_fallo_seguro(self):
        filas = self.filas() + [{"prueba": "suelo 1", "aviso": "fallo_seguro", "distancia_real_m": "", "resultado_app": "libre"}]
        self.assertIn("Criterio 0 casos: **NO se cumple**", a.informe(None, None, a.obstaculos(filas)))

    def test_la_plantilla_tiene_las_veintiseis_pruebas(self):
        r = a.obstaculos(a.leer(AQUI / "plantillas" / "obstaculos.csv"))
        self.assertEqual((r["avances"], r["precaucion"]["n"], r["peligro"]["n"], r["fallo_seguro"]), (10, 10, 10, 0))


if __name__ == "__main__":
    unittest.main()
