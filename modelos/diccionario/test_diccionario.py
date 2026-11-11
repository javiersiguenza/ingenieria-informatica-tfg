# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""D03 — Pruebas del diccionario versionado (objetos.csv) sin modelos ni pesos.

Uso: python3 -m unittest discover -s modelos/diccionario
"""

import tempfile
import unittest
from pathlib import Path

import diccionario as d


class PruebasDiccionario(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.objetos = d.cargar()

    def test_al_menos_cien_objetos(self):  # RF-02
        self.assertGreaterEqual(len(self.objetos), 100)

    def test_csv_coherente(self):
        # Con las anotaciones de T01 descargadas también comprueba los ids de LVIS y COCO.
        self.assertEqual(d.validar(self.objetos, d.categorias_lvis(), d.categorias_coco()), [])

    def test_la_mayoria_se_puede_calibrar(self):  # D04 necesita COCO o LVIS
        sin_datos = [o.id for o in self.objetos if not o.coco and not o.lvis]
        self.assertLessEqual(len(sin_datos), 0.05 * len(self.objetos), sin_datos)

    def test_plurales(self):
        casos = {"ratón": "ratones", "lápiz": "lápices", "taza": "tazas", "móvil": "móviles",
                 "sartén": "sartenes", "cojín": "cojines", "tablet": "tablets", "gafas": None,
                 "DNI": None, "mando a distancia": None}
        for singular, esperado in casos.items():
            self.assertEqual(d.plural(singular), esperado, singular)

    def test_normalizacion_como_en_swift(self):
        self.assertEqual(d.normalizar(" Ratón "), "raton")
        self.assertEqual(d.normalizar("PAÑUELO"), "panuelo")

    def test_detecta_nombres_repetidos(self):
        a, b = self.objetos[0], self.objetos[1]
        b.es = b.es + [a.es[0].upper()]
        self.assertTrue(any("en " + a.id in e for e in d.validar([a, b])))

    def test_rechaza_columnas_de_mas(self):
        with tempfile.TemporaryDirectory() as tmp:
            ruta = Path(tmp) / "malo.csv"
            cabecera = d.CSV.read_text(encoding="utf-8-sig").splitlines()[0]
            ruta.write_text(cabecera + "\nx;Hogar;x;x;0.1;0.2;;;;nota; con punto y coma\n", encoding="utf-8")
            with self.assertRaises(ValueError):
                d.cargar(ruta)


if __name__ == "__main__":
    unittest.main()
