<!-- TFG — Grado en Ingeniería Informática, UNIR · Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only -->
# Guía de interacción sin vista (D18)

Cómo se usa la app sin mirar la pantalla y qué reglas debe seguir cualquier pantalla nueva
(cuenta, D13; privacidad, D16; auditoría final, D11). Los gestos concretos
se validan en el iPhone, con VoiceOver y con la cortina de pantalla.

## 1. Principios

1. **Toda la pantalla principal es una única zona táctil.** No hay que encontrar ningún botón: se
   usa con el pulgar de la mano que sujeta el móvil apuntando hacia delante.
2. **Pocos gestos, siempre los mismos, con y sin VoiceOver.** Con VoiceOver la zona tiene el rasgo
   *uso directo* (`allowsDirectInteraction`): los toques llegan a la app tal cual.
3. **Ningún gesto se queda en silencio.** Si un gesto no vale en ese momento, la app dice por qué.
4. **Nada importante ocurre por accidente.** «Lo tengo» exige mantener pulsado (o responder a la
   pregunta «¿Lo tienes?»); cancelar se confirma siempre por voz; borrar la cuenta pide confirmación.
5. **Una sola voz.** Sin VoiceOver habla la app (velocidad de los Ajustes); con VoiceOver las frases
   se entregan a VoiceOver como anuncios, con su voz y velocidad (peligro = prioridad alta, novedad
   = normal, rutina = baja). Con el micrófono abierto no habla nadie.
6. **Lo visual es solo apoyo.** Estado en letra grande y alto contraste para quien ve poco; la caja
   del detector y el diagnóstico están en el *modo de pruebas* (Ajustes → Desarrollo).

## 2. Gestos de la pantalla principal

| Gesto (un dedo, en cualquier punto) | Acción | Si no vale ahora |
|---|---|---|
| Doble toque | Hablar: «¿dónde están mis gafas?», «cancela», «¿es esto?»… Con el micrófono abierto, lo corta | — |
| Doble toque tras «¿Lo tienes?» | Confirmar que se tiene el objeto | — |
| Un toque | Decir el estado: peligro si lo hay, y dónde está el objeto («Gafas a 1,2 metros, a tu derecha») | Sin búsqueda, lo dice |
| Mantener pulsado (0,6 s) | **Lo tengo**: termina la búsqueda con éxito | «No hay ninguna búsqueda en marcha…» |
| Deslizar hacia abajo | Cancelar la búsqueda | Igual |
| Deslizar hacia arriba | «¿Es esto?» (modelo de visión, D14) | Sin búsqueda o sin modelo: lo explica |
| Deslizar a la izquierda | «¿Qué hay delante?» (descripción, D14) | Sin modelo: lo explica |
| Deslizar a la derecha | Ayuda de los gestos | — |
| Doble toque con dos dedos (Magic Tap) | Igual que el doble toque | — |

Mientras el micrófono está abierto, solo un toque, un doble toque o el Magic Tap hacen algo (cortar
la escucha); el resto se ignora para no tapar lo que dice el usuario. Cada gesto reconocido da un
toque háptico ligero antes de que hable la app.

Con VoiceOver la zona se llama «Zona de búsqueda», su valor es el resumen del estado y ofrece las
mismas órdenes en el rotor de acciones («Hablar», «Lo tengo», «Cancelar la búsqueda», «¿Es esto?»,
«¿Qué hay delante?», «¿Dónde está?», «Ayuda»). El único otro elemento es el botón «Ajustes»
(esquina superior derecha, 56 × 56 pt). Al abrir la app, VoiceOver se coloca en la zona.

La primera vez que se abre la app dice la ayuda; después, se repite deslizando a la derecha o
desde Ajustes. La pantalla no se apaga sola mientras la app está abierta (la cámara y el aviso de
obstáculos trabajan todo el tiempo); con la cortina de pantalla se ve negra pero sigue funcionando.

## 3. Ajustes

Formulario estándar de iOS (lo recorre VoiceOver de arriba abajo; se cierra con «Listo» o el gesto
de escape, la Z con dos dedos): avisos por voz, velocidad de la voz, sonido de guiado, intensidad de
la vibración (nunca baja del 30 %: es la salida principal), probar la voz, cuenta, envío de métricas,
ayuda y modo de pruebas. Los deslizadores dicen su valor en palabras («lenta», «normal», «rápida»).
Velocidad, sonido e intensidad se sincronizan con la cuenta si hay una (RF-19).

## 4. Modo de pruebas

Lo que antes era la pantalla principal (selector de objetos por categorías, caja del detector,
ancla 3D, tiempos y diagnóstico, botones de cada orden). Se activa en Ajustes → Desarrollo. La zona
táctil sigue debajo y responde a los gestos fuera de los controles.

## 5. Reglas para pantallas nuevas (D13, D16 y siguientes)

1. Usar `Form` y controles estándar de SwiftUI; nada de gestos propios fuera de la pantalla principal.
2. Cada control con etiqueta propia y corta; las explicaciones van en el pie de la sección (`footer`),
   no en la etiqueta. Si hay texto visible que repite la etiqueta del control, ocultarlo a VoiceOver.
3. Campos de texto con `textContentType` (`.username`, `.password`, `.newPassword`) para el llavero
   de iOS, teclado adecuado y «Siguiente» para pasar al campo siguiente.
4. Errores: texto visible bajo el formulario, **anuncio** a VoiceOver («Error: …») y el foco de
   VoiceOver salta al error (`@AccessibilityFocusState`). El éxito también se anuncia.
5. Mientras hay una petición en marcha, el botón dice «Un momento…», se desactiva y se anuncia.
6. Acciones irreversibles con alerta de confirmación con «Cancelar» explícito, y solo se dan por
   hechas cuando el servidor lo confirma.
7. Contraste ≥ 4,5:1 (WCAG 2.2, 1.4.3) y objetivos táctiles ≥ 44 × 44 pt.
8. Probar cada pantalla con VoiceOver y con la cortina de pantalla antes de darla por hecha.

## 6. Limitaciones conocidas (a comprobar en el iPhone y en V05)

- El comportamiento del *uso directo* de VoiceOver (si hay que activarlo desde el rotor o basta con
  tocar la zona) depende de la versión de iOS: falta comprobarlo en el iPhone.
- Con VoiceOver, las frases de rutina tienen prioridad baja y VoiceOver puede descartarlas si está
  hablando; el árbitro las repite a los pocos segundos.
- El toque simple espera un instante (~0,3 s) para descartar que sea doble.
- La app no sabe cuándo termina un anuncio de VoiceOver salvo por su notificación: el tono de
  guiado puede no atenuarse en algún anuncio.
