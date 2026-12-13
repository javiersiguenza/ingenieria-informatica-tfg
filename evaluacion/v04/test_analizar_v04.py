# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Pruebas del análisis de V04 con casos calculados a mano y datos sintéticos."""
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import analizar_v04 as v04  # noqa: E402
from estadistica import (fisher_exacto, mediana_bootstrap, permutacion_de_medianas, spearman,  # noqa: E402
                         wilson)


class Estadistica(unittest.TestCase):
    def test_wilson_coincide_con_valores_publicados(self):
        inf, sup = wilson(5, 10)
        self.assertAlmostEqual(inf, 0.2366, places=3)
        self.assertAlmostEqual(sup, 0.7634, places=3)
        inf, sup = wilson(0, 10)
        self.assertEqual(inf, 0)
        self.assertAlmostEqual(sup, 0.2775, places=3)
        self.assertEqual(wilson(0, 0), (0.0, 1.0))

    def test_fisher_del_te(self):
        # Tabla clásica de Fisher (3, 1, 1, 3): p bilateral 34/70.
        self.assertAlmostEqual(fisher_exacto(3, 1, 1, 3), 34 / 70)
        self.assertAlmostEqual(fisher_exacto(5, 0, 0, 5), 2 / 252)
        self.assertEqual(fisher_exacto(4, 2, 4, 2), 1.0)

    def test_bootstrap(self):
        m, inf, sup = mediana_bootstrap([10, 12, 14, 16, 18, 20, 22])
        self.assertEqual(m, 16)
        self.assertTrue(10 <= inf <= 16 <= sup <= 22)
        self.assertEqual(mediana_bootstrap([5, 7]), (6, None, None))
        self.assertEqual(mediana_bootstrap([]), (None, None, None))
        self.assertEqual(mediana_bootstrap([1, 5, 9, 30]), mediana_bootstrap([1, 5, 9, 30]))  # semilla fija

    def test_permutacion(self):
        separados = permutacion_de_medianas([1, 2, 3, 4, 5, 6, 7, 8], [21, 22, 23, 24, 25, 26, 27, 28])
        self.assertLess(separados, 0.01)
        self.assertGreater(permutacion_de_medianas([1, 5, 9, 13], [2, 6, 8, 14]), 0.5)
        self.assertIsNone(permutacion_de_medianas([1], [2, 3]))

    def test_spearman(self):
        self.assertAlmostEqual(spearman([1, 2, 3, 4], [10, 20, 30, 400]), 1)
        self.assertAlmostEqual(spearman([1, 2, 3, 4], [4, 3, 2, 1]), -1)
        self.assertAlmostEqual(spearman([1, 2, 3, 4, 5], [2, 1, 4, 3, 5]), 0.8)
        self.assertIsNone(spearman([1, 2], [1, 2]))
        self.assertIsNone(spearman([1, 1, 1], [1, 2, 3]))


def deteccion():
    def orbit(nombre, videos, localizados, fotograma):
        return {"nombre": nombre, "videos": videos, "videos_localizados": localizados / videos,
                "videos_primera_erronea": 0.0, "exhaustividad_fotograma": fotograma}

    def coco(nombre, exhaustividad, alarmas):
        return {"nombre": nombre, "calibrado": {"exhaustividad": exhaustividad, "alarmas": alarmas}}

    return {"orbit": {"objetos": {"a": orbit("a", 20, 5, 0.1), "b": orbit("b", 10, 9, 0.6), "c": orbit("c", 4, 2, 0.3)},
                      "total": {"videos": 34, "videos_localizados": 16 / 34}},
            "coco_lvis": {"objetos": {"a": coco("a", 0.5, 0.01), "b": coco("b", 0.8, 0.03), "c": coco("c", 0.2, 0.0),
                                      "d": coco("d", 0.9, 0.0)},
                          "resumen": {"calibrado": {"exhaustividad": 0.6, "objetos_con_alarmas_sobre_2": 1},
                                      "localizacion": {"objetos_con_alarmas_sobre_2": 0}}}}


class Deteccion(unittest.TestCase):
    def test_orbit_recupera_los_recuentos_y_ordena(self):
        filas = v04.deteccion_orbit(deteccion())
        self.assertEqual([f["nombre"] for f in filas], ["b", "c", "a"])
        self.assertEqual(filas[0]["localizados"], 9)
        self.assertTrue(filas[2]["inferior"] < 0.25 < filas[2]["superior"])

    def test_brecha_solo_con_objetos_comunes(self):
        pares, rho = v04.brecha_de_dominio(deteccion())
        self.assertEqual({p["nombre"] for p in pares}, {"a", "b", "c"})
        self.assertEqual(pares[0]["nombre"], "a")  # la mayor caída: 0,5 → 0,1
        self.assertAlmostEqual(rho, 0.5)


def informe_de_resistencia():
    muestras = [{"segundo": 0, "bateria": 0.8, "enchufado": False, "estado_termico": "nominal", "memoria_mb": 500}]
    for minuto, (fps, termico) in enumerate([(26, "nominal"), (24, "fair"), (14, "serious"), (20, "serious")], start=1):
        muestras.append({"segundo": 60 * minuto, "bateria": 0.8 - 0.01 * minuto, "enchufado": False,
                         "estado_termico": termico, "memoria_mb": 1000 + minuto, "fps": fps,
                         "total_p95_ms": 100 + 10 * minuto})
    return {"inicio": "2026-12-09T09:00:00Z", "muestras": muestras}


class Resistencia(unittest.TestCase):
    def test_resumen(self):
        r = v04.resumen_de_resistencia(informe_de_resistencia())
        self.assertEqual((r["minutos"], r["fps_medio"], r["fps_min"], r["minutos_bajo_15"]), (4, 21, 14, 1))
        self.assertEqual((r["termico_inicial"], r["termico_peor"], r["minuto_serious"]), ("nominal", "serious", 3))
        self.assertEqual(r["peor_p95_ms"], 140)
        self.assertAlmostEqual(r["bateria_por_hora"], 60)  # 4 puntos en 4 minutos
        self.assertEqual(r["memoria_max_mb"], 1004)

    def test_enchufado_no_da_bateria(self):
        informe = informe_de_resistencia()
        informe["muestras"][2]["enchufado"] = True
        self.assertIsNone(v04.resumen_de_resistencia(informe)["bateria_por_hora"])


def sesion(i, escenario, resultado, segundos, inicio="2026-12-10T10:00:00Z"):
    eventos = [{"tipo": "deteccion", "t_ms": 2000, "datos": {"hito": "localizado"}},
               {"tipo": "deteccion", "t_ms": 9000, "datos": {"hito": "localizado"}},
               {"tipo": "verificacion", "t_ms": 100, "datos": {"metodo": "tamano", "candidatos": 3}},
               {"tipo": "verificacion", "t_ms": 300, "datos": {"metodo": "vlm", "veredicto": "si"}}]
    s = {"id": f"s{i}", "inicio": inicio, "resultado": resultado, "duracion_ms": int(segundos * 1000),
         "objeto_en": "mouse", "fps_medio": 20.0, "eventos": eventos}
    if escenario is not None:
        s["escenario_id"] = escenario
    return s


class Escenarios(unittest.TestCase):
    def exportar(self, carpeta, nombre, sesiones):
        ruta = Path(carpeta) / nombre
        ruta.write_text(json.dumps({"formato": 1, "sesiones": sesiones}), encoding="utf-8")
        return ruta

    def test_metricas_sin_repetir_sin_escenario_y_sin_antiguas(self):
        with tempfile.TemporaryDirectory() as carpeta:
            a = self.exportar(carpeta, "a.json", [sesion(1, 1, "encontrado", 20), sesion(2, None, "encontrado", 5),
                                                  sesion(3, 2, "tiempo", 180, inicio="2026-11-20T10:00:00Z")])
            b = self.exportar(carpeta, "b.json", [sesion(1, 1, "encontrado", 20), sesion(4, 2, "cancelado", 40)])
            from datetime import date
            intentos = v04.intentos_de_metricas([a, b], date(2026, 11, 24))
        self.assertEqual(sorted((i["escenario"], i["encontrado"]) for i in intentos), [(1, True), (2, False)])
        primero = next(i for i in intentos if i["escenario"] == 1)
        self.assertEqual(primero["localizado_s"], 2.0)  # el primer «localizado», no el último
        self.assertEqual((primero["rachas_de_tamano"], primero["candidatos_descartados"]), (1, 3))

    def test_hoja_de_intentos(self):
        with tempfile.TemporaryDirectory() as carpeta:
            ruta = Path(carpeta) / "intentos.csv"
            ruta.write_text("﻿escenario_id;objeto;ubicacion;ojos_vendados;encontrado;segundos;rechazos;notas\n"
                            "1;ratón;mesa;sí;si;23,5;1;\n1;ratón;sofá;si;no;;0;\n2;taza;mesa;no;;;;sin hacer\n",
                            encoding="utf-8")
            intentos = v04.leer_intentos(ruta)
            self.assertEqual(len(intentos), 2)
            self.assertEqual((intentos[0]["segundos"], intentos[0]["rechazos"], intentos[0]["vendados"]), (23.5, 1, True))
            self.assertFalse(intentos[1]["encontrado"])
            ruta.write_text("escenario_id;objeto;ubicacion;ojos_vendados;encontrado;segundos;rechazos;notas\n"
                            "uno;ratón;mesa;si;si;3;0;\n", encoding="utf-8")
            with self.assertRaises(SystemExit):
                v04.leer_intentos(ruta)

    def intento(self, escenario, encontrado, segundos, vendados=True, rechazos=0):
        return {"escenario": escenario, "objeto": "x", "ubicacion": "", "vendados": vendados,
                "encontrado": encontrado, "segundos": segundos, "rechazos": rechazos}

    def test_resumen_y_contrastes(self):
        intentos = ([self.intento(1, True, t) for t in (10, 12, 14, 16, 18)] + [self.intento(1, False, 180)]
                    + [self.intento(2, True, t, vendados=False) for t in (60, 70)]
                    + [self.intento(2, False, 180, vendados=False, rechazos=2) for _ in range(4)])
        grupos, contrastes, vendados = v04.analizar_escenarios(intentos)
        self.assertEqual((grupos[1]["n"], grupos[1]["exitos"], grupos[1]["mediana_s"]), (6, 5, 14))
        self.assertEqual(grupos[2]["tiempos"], [60, 70])  # los fallos no entran en el tiempo hasta encontrar
        self.assertAlmostEqual(grupos[2]["rechazos_medios"], 8 / 6)
        self.assertAlmostEqual(contrastes[(1, 2)]["p_exito"], fisher_exacto(5, 1, 2, 4))
        self.assertEqual(vendados, 6)
        self.assertNotIn((3, 4), contrastes)

    def test_el_informe_dice_lo_que_falta(self):
        texto, grupos = v04.informe(deteccion(), [], {"distancia.csv": (0, 30)}, [], "")
        self.assertIn("**Sin medidas.**", texto)
        self.assertIn("**Sin datos.**", texto)
        self.assertIn("Sin informes de resistencia", texto)
        self.assertEqual(grupos, {})

    def test_el_informe_con_escenarios(self):
        intentos = [self.intento(1, True, 10 + i) for i in range(6)] + [self.intento(2, i < 2, 50 + i) for i in range(6)]
        pasadas = [v04.resumen_de_resistencia(informe_de_resistencia())]
        texto, grupos = v04.informe(deteccion(), pasadas, {"distancia.csv": (30, 30)}, intentos, "hoja")
        self.assertIn("1 · Guiado de la app | 6 | 6 | 100 %", texto)
        self.assertIn("Escenario 1 frente a 2", texto)
        self.assertIn("analizar_v03.py", texto)
        with tempfile.TemporaryDirectory() as carpeta:
            hechas = v04.figuras(Path(carpeta), deteccion(), pasadas, grupos)
            for nombre in hechas:
                self.assertGreater((Path(carpeta) / nombre).stat().st_size, 1000)


if __name__ == "__main__":
    unittest.main()
