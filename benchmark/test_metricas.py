# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Q01 — Pruebas de las métricas de detección (IoU, emparejamiento y AP al estilo COCO).

Son las funciones que producen los mAP50 de T03, D02, D04 y V02 citados en la memoria: un error aquí
cambiaría todas las tablas. Casos calculados a mano; no necesitan datos ni modelos.

Uso: poc/.venv/bin/python -m unittest discover -s benchmark -p "test_*.py"
"""

import math
import unittest

import numpy as np

import precision_coco_lvis as m

N_UMBRALES = len(m.UMBRALES_IOU)  # 0,50 … 0,95


class PruebasIoU(unittest.TestCase):
    def test_casos_basicos(self):
        a = np.array([[0, 0, 2, 2]], dtype=float)
        b = np.array([[0, 0, 2, 2], [1, 0, 3, 2], [5, 5, 6, 6], [0, 0, 1, 1]], dtype=float)
        np.testing.assert_allclose(m.iou(a, b), [[1, 1 / 3, 0, 0.25]], atol=1e-6)

    def test_forma_y_vacios(self):
        self.assertEqual(m.iou(np.zeros((3, 4)) + [0, 0, 1, 1], np.zeros((2, 4)) + [0, 0, 1, 1]).shape, (3, 2))
        self.assertEqual(m.iou(np.zeros((0, 4)), np.ones((2, 4))).shape, (0, 2))
        self.assertEqual(m.iou(np.ones((2, 4)), np.zeros((0, 4))).shape, (2, 0))


class PruebasEmparejar(unittest.TestCase):
    gt = np.array([[0, 0, 10, 10]], dtype=float)
    sin_ignorar = np.array([False])

    def test_cada_caja_anotada_solo_cuenta_una_vez(self):
        # Dos detecciones sobre la misma caja: acierta la de mayor puntuación, la otra es duplicado (FP).
        det = np.array([[0, 0, 10, 10], [0, 0, 10, 10]], dtype=float)
        e = m.emparejar(det, np.array([0.3, 0.9]), self.gt, self.sin_ignorar, "P")
        self.assertTrue((e[1] == 1).all())
        self.assertTrue((e[0] == 0).all())

    def test_acierto_segun_el_umbral_de_iou(self):
        # IoU = 72 / 100 = 0,72 → acierto en 0,50…0,70 (5 umbrales) y fallo en 0,75…0,95.
        det = np.array([[0, 0, 10, 7.2]], dtype=float)
        e = m.emparejar(det, np.array([0.8]), self.gt, self.sin_ignorar, "P")
        self.assertEqual(e[0].tolist(), [1] * 5 + [0] * (N_UMBRALES - 5))

    def test_imagen_negativa_todo_es_falso_positivo(self):
        det = np.array([[0, 0, 10, 10]], dtype=float)
        self.assertTrue((m.emparejar(det, np.array([0.9]), np.zeros((0, 4)), np.zeros(0, bool), "N") == 0).all())
        self.assertTrue((m.emparejar(det, np.array([0.9]), self.gt, self.sin_ignorar, "N") == 0).all())

    def test_cajas_iscrowd_no_cuentan(self):
        det = np.array([[0, 0, 10, 10]], dtype=float)
        e = m.emparejar(det, np.array([0.9]), self.gt, np.array([True]), "P")
        self.assertTrue((e == -1).all())

    def test_positivo_no_exhaustivo_no_penaliza_lo_no_anotado(self):
        # Estado p (LVIS no exhaustivo): una detección lejos de la caja puede ser otra instancia sin anotar.
        det = np.array([[0, 0, 10, 10], [50, 50, 60, 60]], dtype=float)
        e = m.emparejar(det, np.array([0.9, 0.8]), self.gt, self.sin_ignorar, "p")
        self.assertTrue((e[0] == 1).all())
        self.assertTrue((e[1] == -1).all())
        # En una imagen P (exhaustiva) la misma detección es un falso positivo.
        e = m.emparejar(det, np.array([0.9, 0.8]), self.gt, self.sin_ignorar, "P")
        self.assertTrue((e[1] == 0).all())


class PruebasPrecisionMedia(unittest.TestCase):
    def test_ranking_perfecto(self):
        self.assertAlmostEqual(m.precision_media(np.array([0.9, 0.2]), np.array([1, 0]), 1), 1.0)

    def test_falso_positivo_por_delante(self):
        # Precisión 0,5 al llegar a exhaustividad 1; la interpolación la extiende a los 101 puntos.
        self.assertAlmostEqual(m.precision_media(np.array([0.9, 0.2]), np.array([0, 1]), 1), 0.5)

    def test_exhaustividad_incompleta(self):
        # 1 de 2 cajas encontrada con precisión 1: puntos de exhaustividad 0,00…0,50 → 51 de 101.
        self.assertAlmostEqual(m.precision_media(np.array([0.9]), np.array([1]), 2), 51 / 101)

    def test_casos_limite(self):
        self.assertTrue(math.isnan(m.precision_media(np.array([0.5]), np.array([0]), 0)))
        self.assertEqual(m.precision_media(np.array([]), np.array([]), 3), 0.0)

    def test_no_depende_del_orden_de_entrada(self):
        p = np.array([0.1, 0.8, 0.5, 0.9, 0.3])
        a = np.array([0, 1, 0, 1, 1])
        orden = np.array([3, 0, 4, 1, 2])
        self.assertAlmostEqual(m.precision_media(p, a, 4), m.precision_media(p[orden], a[orden], 4))


class PruebasSeleccion(unittest.TestCase):
    def test_reproducible_y_con_todas_las_positivas(self):
        imagenes = [{"id": i, "estados": {"taza": "P" if i < 3 else ("p" if i == 3 else "N")}} for i in range(20)]
        s1 = m.seleccionar_imagenes(imagenes, "taza", max_negativos=5, limite=None)
        s2 = m.seleccionar_imagenes(list(reversed(imagenes)), "taza", max_negativos=5, limite=None)
        self.assertEqual(len(s1), 4 + 5)
        self.assertEqual({im["id"] for im in s1[:4]}, {0, 1, 2, 3})
        # Las negativas elegidas no dependen del orden en que vengan las imágenes (semilla fija por objeto).
        self.assertEqual([im["id"] for im in s1[4:]], [im["id"] for im in s2[4:]])


if __name__ == "__main__":
    unittest.main()
