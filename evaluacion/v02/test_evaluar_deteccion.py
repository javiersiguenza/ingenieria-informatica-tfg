# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Pruebas del análisis de V02 con casos calculados a mano (sin modelos ni datasets)."""
import sys
import unittest
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).parent))
import evaluar_deteccion as e  # noqa: E402


def f(punt, presente=1, acierto=1):
    return [punt, presente, acierto]


class Geometria(unittest.TestCase):
    def test_iou(self):
        self.assertAlmostEqual(e.iou(np.array([0, 0, 10, 10]), [[0, 0, 10, 10]])[0], 1)
        self.assertAlmostEqual(e.iou(np.array([0, 0, 10, 10]), [[5, 0, 15, 10]])[0], 1 / 3)
        self.assertEqual(e.iou(np.array([0, 0, 10, 10]), [[20, 20, 30, 30]])[0], 0)

    def test_la_mejor_deteccion_se_devuelve_en_pixeles_de_la_imagen_original(self):
        salida = np.zeros((1, 5, 8400), dtype=np.float32)
        salida[0, :, 7] = [320, 320, 100, 50, 0.9]   # centro del lienzo de 640
        salida[0, :, 9] = [100, 100, 10, 10, 0.4]
        # Imagen de 1280 × 640: r = 0,5 y 160 px de borde arriba.
        caja, p = e.mejor_deteccion(salida, 0.5, 0, 160)
        self.assertAlmostEqual(p, 0.9, places=5)
        np.testing.assert_allclose(caja, [540, 270, 740, 370])

    def test_etiqueta_con_cajas_validas_e_iscrowd(self):
        caja = np.array([0, 0, 10, 10])
        self.assertEqual(e.etiqueta_coco(caja, [[0, 0, 10, 10, 0]]), 1)
        self.assertEqual(e.etiqueta_coco(caja, [[0, 0, 10, 10, 1]]), -1)
        self.assertEqual(e.etiqueta_coco(caja, [[50, 50, 10, 10, 0]]), 0)
        self.assertEqual(e.etiqueta_coco(caja, []), 0)


class TasasPorImagen(unittest.TestCase):
    IMAGENES = [
        {"estado": "P", "punt": 0.6, "etiq": 1}, {"estado": "P", "punt": 0.6, "etiq": 0},
        {"estado": "P", "punt": 0.1, "etiq": 1}, {"estado": "p", "punt": 0.6, "etiq": 0},
        {"estado": "N", "punt": 0.5, "etiq": 0}, {"estado": "N", "punt": 0.1, "etiq": 0},
        {"estado": "N", "punt": 0.1, "etiq": 0}, {"estado": "N", "punt": 0.1, "etiq": 0},
    ]

    def test_exhaustividad_alarmas_y_errores_de_posicion(self):
        t = e.tasas_coco(self.IMAGENES, 0.3)
        self.assertEqual((t["n_pos"], t["n_neg"]), (4, 4))
        self.assertAlmostEqual(t["exhaustividad"], 1 / 4)
        self.assertAlmostEqual(t["alarmas"], 1 / 4)
        # El error de posición solo cuenta en las imágenes anotadas de forma exhaustiva (P).
        self.assertAlmostEqual(t["errores_posicion"], 1 / 3)

    def test_con_un_umbral_bajo_entra_todo(self):
        t = e.tasas_coco(self.IMAGENES, 0.05)
        self.assertAlmostEqual(t["exhaustividad"], 2 / 4)
        self.assertAlmostEqual(t["alarmas"], 1)


class FiltroTemporal(unittest.TestCase):
    def test_localizar_exige_cinco_de_ocho_con_el_umbral_de_inicio(self):
        # Umbral 0,2 → inicio 0,3. Cuatro fotogramas por encima no bastan; el quinto confirma.
        video = [f(0.35)] * 4 + [f(0.25)] * 2 + [f(0.35)]
        self.assertEqual(e.simular_filtro(video, 0.2), [None] * 6 + [True])

    def test_un_destello_no_localiza(self):
        video = [f(0.9)] * 3 + [f(0.0)] * 10
        self.assertEqual(e.simular_filtro(video, 0.2), [None] * 13)

    def test_una_vez_localizado_basta_el_umbral_calibrado(self):
        video = [f(0.35)] * 5 + [f(0.22)] * 3
        self.assertEqual(e.simular_filtro(video, 0.2), [None] * 4 + [True] * 4)

    def test_si_se_pierde_del_todo_hay_que_volver_a_localizar(self):
        video = [f(0.35)] * 5 + [f(0.0)] * 5 + [f(0.22)] * 6
        salida = e.simular_filtro(video, 0.2)
        self.assertEqual(salida[:5], [None] * 4 + [True])
        self.assertEqual(salida[5:], [None] * 11)  # 0,22 no llega al umbral de inicio (0,3)

    def test_una_deteccion_confirmada_en_otro_sitio_cuenta_como_error(self):
        video = [f(0.5, 1, 0)] * 5
        self.assertEqual(e.simular_filtro(video, 0.2)[-1], False)


class ResumenDeVideo(unittest.TestCase):
    def test_tiempo_hasta_localizar_desde_que_el_objeto_entra_en_la_imagen(self):
        video = [f(0.0, 0, 0)] * 30 + [f(0.5)] * 30
        r = e.resumen_video(video, 0.2)
        self.assertTrue(r["localizado"])
        self.assertFalse(r["primera_localizacion_erronea"])
        self.assertAlmostEqual(r["segundos_hasta_localizar"], 4 / e.FPS_ORBIT)
        self.assertEqual((r["presentes"], r["ausentes"], r["aciertos"], r["alarmas"]), (30, 30, 30, 0))
        self.assertEqual(r["confirmados_bien"], 26)

    def test_alarma_con_el_objeto_fuera_de_la_imagen_y_primera_localizacion_erronea(self):
        video = [f(0.5, 0, 0)] * 10 + [f(0.5)] * 10
        r = e.resumen_video(video, 0.2)
        self.assertEqual(r["alarmas"], 10)
        self.assertTrue(r["primera_localizacion_erronea"])
        self.assertTrue(r["localizado"])

    def test_objeto_que_nunca_se_detecta(self):
        r = e.resumen_video([f(0.05)] * 50, 0.2)
        self.assertFalse(r["localizado"])
        self.assertIsNone(r["segundos_hasta_localizar"])


if __name__ == "__main__":
    unittest.main()
