# TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
# Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
"""Límite de peticiones en memoria con ventana deslizante (RNF-09).

Frena la fuerza bruta contra el inicio de sesión y el alta masiva de cuentas. Vive en la memoria
del proceso: sirve porque la API se ejecuta en un único proceso (S05) y se pone a cero al
reiniciarla. Con varios procesos haría falta un almacén compartido.
"""

import math
import threading
import time
from collections import deque
from collections.abc import Callable

_LIMPIAR_CADA = 1000  # anotaciones entre dos limpiezas de claves sin actividad


class Limitador:
    def __init__(self, reloj: Callable[[], float] = time.monotonic) -> None:
        self._reloj = reloj
        self._marcas: dict[str, tuple[deque[float], float]] = {}
        self._cerrojo = threading.Lock()
        self._anotaciones = 0

    def espera(self, clave: str, maximo: int, ventana_s: float) -> int:
        """Segundos que faltan para admitir otra petición con esa clave (0 = se admite ya)."""
        with self._cerrojo:
            return self._espera(clave, maximo, ventana_s)

    def anotar(self, clave: str, ventana_s: float) -> None:
        """Cuenta una petición (o un fallo) para esa clave."""
        with self._cerrojo:
            self._anotar(clave, ventana_s)

    def consumir(self, clave: str, maximo: int, ventana_s: float) -> int:
        """Si cabe otra petición la cuenta y devuelve 0; si no, los segundos de espera."""
        with self._cerrojo:
            espera = self._espera(clave, maximo, ventana_s)
            if espera == 0:
                self._anotar(clave, ventana_s)
            return espera

    def olvidar(self, clave: str) -> None:
        with self._cerrojo:
            self._marcas.pop(clave, None)

    def _vigentes(self, clave: str, ventana_s: float) -> deque[float]:
        marcas = self._marcas.get(clave, (deque(), ventana_s))[0]
        limite = self._reloj() - ventana_s
        while marcas and marcas[0] <= limite:
            marcas.popleft()
        return marcas

    def _espera(self, clave: str, maximo: int, ventana_s: float) -> int:
        marcas = self._vigentes(clave, ventana_s)
        if len(marcas) < maximo:
            return 0
        # Se libera un hueco cuando sale de la ventana la marca que ocupa el puesto «maximo»
        # contando desde la más reciente.
        return max(1, math.ceil(marcas[-maximo] + ventana_s - self._reloj()))

    def _anotar(self, clave: str, ventana_s: float) -> None:
        marcas = self._vigentes(clave, ventana_s)
        marcas.append(self._reloj())
        self._marcas[clave] = (marcas, ventana_s)
        self._anotaciones += 1
        if self._anotaciones % _LIMPIAR_CADA == 0:
            momento = self._reloj()
            for otra, (suyas, ventana) in list(self._marcas.items()):
                if not suyas or suyas[-1] <= momento - ventana:
                    del self._marcas[otra]
