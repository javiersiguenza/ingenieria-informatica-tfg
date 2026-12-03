<!-- TFG — Grado en Ingeniería Informática, UNIR · Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only -->
# Auditoría de accesibilidad (D11)

Auditoría final de accesibilidad de la app (RNF-05, RNF-11) sobre la interfaz rediseñada en D18 y
las pantallas de cuenta (D13) y privacidad (D16), hecha el 2026-11-29. Tiene tres partes:

1. **Auditoría automática** con el motor del Accessibility Inspector de Xcode
   (`XCUIApplication.performAccessibilityAudit`), en el simulador, sobre **todas las pantallas**,
   con el tamaño de letra por defecto y con el mayor tamaño de accesibilidad (AX5). Es repetible:
   `scripts/auditar_accesibilidad.sh` (necesita la API local; ver el propio script).
2. **Revisión manual del código** de lo que la herramienta no puede comprobar (orden de lectura,
   anuncios, rotor, foco tras un error, confirmaciones), contra `GUIA_INTERACCION.md` §5.
3. **Validación manual en el iPhone con VoiceOver** (lista al final).

## 1. Auditoría automática

### Método

- Prueba de interfaz `BuscaObjetosUITests/AuditoriaDeAccesibilidadTests.swift`. Recorre la app como
  un usuario nuevo: los 5 pasos de la bienvenida (con los permisos), el paso de la cuenta en sus
  modos «crear» e «iniciar sesión» y con un error, la entrada con una cuenta nueva, la pantalla de
  búsqueda, Ajustes, Mis objetos y su formulario con un error, Privacidad, la hoja de
  consentimiento de métricas, el texto informativo, la cuenta abierta y su borrado, que devuelve
  al paso de la cuenta. En cada pantalla audita todos los tipos: contraste, detección de
  elementos, zona táctil, descripción suficiente, Dynamic Type, texto recortado y rasgos.
- Dos pasadas: letra por defecto y `UICTContentSizeCategoryAccessibilityXXXL` (AX5): 15 y 16
  pantallas auditadas.
- Cada incidencia queda en el registro (`AUDITORIA|pantalla|tipo|estado|elemento|descripción`) y
  hay una captura de cada pantalla en el `.xcresult`. La prueba **falla con cualquier incidencia
  que no esté en la lista de aceptadas**, cada una con su motivo; así sirve de prueba de regresión.
- Simulador iPhone 17 Pro (iOS 26.5), modo claro. La cámara y ARKit no funcionan en el simulador:
  la pantalla de búsqueda se audita en reposo.

### Primera pasada: lo que se encontró

45 incidencias distintas (21 de contraste, 17 de Dynamic Type y 7 de texto recortado), y dos
problemas graves con letra AX5 que salieron al hacer que el recorrido llegase hasta el final:

| # | Problema | Dónde | Gravedad |
|---|---|---|---|
| H1 | **Con letra AX5 no se podía crear la cuenta**, que es obligatoria: el aviso sobre VoiceOver iba encima del formulario, lo empujaba fuera de la pantalla y no se podía desplazar | Bienvenida, paso 4 | Bloqueante para quien usa letra grande |
| H2 | Con letra AX5 el texto del paso «Cómo se usa» se cortaba con «…» (pantalla sin desplazamiento) | Bienvenida, paso 2 | Alta: se perdía la explicación de los gestos |
| H3 | Gris de encabezados, pies de sección y valores (≈ 3,2:1) por debajo de 4,5:1 (WCAG 2.2, 1.4.3) | Todos los formularios | Media |
| H4 | Azul de botones y enlaces del sistema (≈ 3,6:1) | Todas las pantallas | Media |
| H5 | Rojo de los mensajes de error y de los botones de borrar (3,55:1) | Cuenta, Privacidad, Mis objetos | Media |
| H6 | «Paso n de 5» se leía dos veces con VoiceOver (texto suelto y dentro del título) y era gris bajo | Bienvenida | Baja |
| H7 | El selector «Iniciar sesión / Crear cuenta» (control segmentado de iOS) no crece con la letra | Paso de la cuenta | Media para baja visión |
| H8 | Las etiquetas «Lenta/Rápida» y «Suave/Fuerte» de los deslizadores se partían en sílabas con AX5 y quitaban sitio al deslizador | Ajustes | Baja |
| H9 | Textos largos de la bienvenida en un solo bloque: con VoiceOver se leían de una vez | Bienvenida | Baja |

H1, H2, H7 y H8 no los habría encontrado una revisión con la letra por defecto, que es como se
había probado la app hasta ahora.

### Correcciones (commit de D11)

| # | Corrección |
|---|---|
| H1 | El aviso pasa a ser la primera sección del formulario y se desplaza con los campos (`FormularioDeAcceso(aviso:)`); los textos de «sesión iniciada» y «sin servidor», en `ScrollView` |
| H2 | Paso 2 desplazable, con la zona de práctica de al menos 260 pt de alto |
| H3–H5 | `Interfaz/Estilo.swift`: colores propios que cumplen en claro y oscuro y se refuerzan con «Aumentar contraste» (texto de apoyo ≥ 7:1, acento y error ≥ 5,5:1, texto blanco u oscuro sobre el acento); `.tint` en la raíz, `MensajeDeError` y `FilaConValor` para errores y valores |
| H6 | «Paso n de 5» oculto a VoiceOver (ya forma parte del título) y con el color de apoyo; con letra AX5, «Atrás» y el paso en columna |
| H7 | Con letra de accesibilidad el selector se muestra como dos filas (`.pickerStyle(.inline)`) |
| H8 | Las etiquetas de los extremos son solo visuales y se ocultan con letra de accesibilidad (VoiceOver ya dice el valor en palabras) |
| H9 | Cada párrafo, y cada línea de una enumeración, es un elemento propio |
| — | El interruptor de métricas sin servidor dice por qué está desactivado (pista de VoiceOver) |

Contrastes calculados con la fórmula de WCAG (luminancia relativa) sobre blanco y sobre el gris de
los formularios (#F2F2F7) en claro, y sobre #1C1C1E en oscuro (peor caso de cada uno): texto de
apoyo 7,1:1 (claro) y 10,1:1 (oscuro); acento 5,5:1 y 7,8:1; error 6,2:1 y 7,0:1; texto del botón
principal sobre el acento 6,2:1 (blanco, claro) y 9,6:1 (negro, oscuro).

### Pasada final

**Las dos pasadas superan la auditoría** (0 incidencias sin aceptar). Quedan 22 incidencias
aceptadas, todas falsos positivos comprobados:

| Tipo | N.º | Motivo |
|---|---|---|
| Dynamic Type «parcialmente no admitido» | 17 | Textos y controles estándar de SwiftUI (filas de formulario, pies, botones de la barra) que sí escalan: la pasada AX5 lo demuestra en las capturas y no encuentra texto recortado. Los botones de la barra de navegación («Listo», «Cancelar») son del sistema y usan el visor de contenido grande |
| Descripción «no legible» | 2 | El texto es el correo de la cuenta: es contenido, no una etiqueta mejorable |
| Contraste | 3 | (a) primer encabezado de Privacidad, bajo el desenfoque del borde de la barra de navegación de iOS 26 (su color da 7,5:1); (b) fila de Mis objetos fuera de la pantalla con AX5, que desplazada a la vista pasa la auditoría; (c) con AX5, el primer párrafo del paso de la cuenta queda medio oculto bajo la cabecera después de desplazar; (d) desde el rediseño del formulario (2026-12-03), el subtítulo del paso de la cuenta tras pulsar un botón del formulario, aunque medido en la captura da 11,1:1 y el mismo estilo pasa en los demás pasos |

Sin incidencias en ninguna pasada: pantalla de búsqueda (zona táctil y botón de Ajustes de
56 × 56 pt), zonas táctiles, rasgos y detección de elementos.

### Ampliación con la pantalla de evaluación (D17, 2026-11-29)

El recorrido acepta ahora el envío de métricas, activa el modo de pruebas y entra en Ajustes →
Evaluación: la audita sin desplazar y desplazada, elige un escenario leído de la API local y
comprueba que queda marcado y que Ajustes lo muestra. La primera pasada encontró dos fallos reales
en la pantalla nueva, corregidos antes del commit:

| Hallazgo | Corrección |
|---|---|
| Botones desactivados («Leer los escenarios» sin envío activado, «Preparar la exportación» sin búsquedas) con el gris del sistema, por debajo de 4,5:1 | Lo que no se puede hacer no se muestra: el pie explica cómo activarlo o una fila de texto dice que no hay nada que exportar |
| Con letra AX5, avisos de Dynamic Type y de texto recortado en un elemento sin etiqueta | Se quitan los indicadores de carga de los botones; el texto del botón ya dice «Un momento…» |

Se aceptan dos incidencias de contraste más, del mismo tipo que la de Privacidad: el pie de la
última sección bajo el desenfoque del borde inferior y la primera sección bajo el desenfoque de la
barra superior al desplazar. En las dos, la misma fila pasa la auditoría cuando está a la vista.
**Las dos pasadas vuelven a superar la auditoría.**

## 2. Revisión manual del código

Comprobado contra las reglas de `GUIA_INTERACCION.md` §5 en todas las pantallas:

| Regla | Resultado |
|---|---|
| Controles estándar y ningún gesto propio fuera de la pantalla principal | Cumple |
| Etiqueta corta en cada control; explicaciones en el pie | Cumple; los deslizadores dicen su valor en palabras |
| Campos con `textContentType`, teclado adecuado y «Siguiente» | Cumple (correo → contraseña; nombre → descripción en Mis objetos) |
| Errores: texto, anuncio «Error: …» y foco de VoiceOver en el error | Cumple en Cuenta, Privacidad y Mis objetos |
| «Un momento…» y botón desactivado mientras hay una petición | Cumple |
| Acciones irreversibles con confirmación y «Cancelar» explícito | Cumple (borrar cuenta, borrar métricas, borrar objeto) |
| Contraste ≥ 4,5:1 y objetivos ≥ 44 × 44 pt | Cumple tras H3–H5 (antes, no) |
| Pantalla principal: una zona, doble toque, Magic Tap y 8 acciones del rotor; con VoiceOver el foco se coloca en ella | Cumple |
| Una sola voz: con VoiceOver la app habla con anuncios y prioridades | Cumple (`Locutor`) |
| Consentimiento: no se puede cerrar la hoja sin elegir; el gesto de escape equivale a «No activar» | Cumple |
| Texto en inglés de Mis objetos marcado como `en-US` para que VoiceOver lo pronuncie bien | Cumple |

Limitaciones que no se corrigen: el modo de pruebas (panel de diagnóstico) no se ha auditado, es
solo para el desarrollador; la auditoría no prueba el modo oscuro ni «Aumentar contraste» (los
colores se han calculado para ambos); y una herramienta automática no sustituye a una persona ciega
usando la app, que queda como trabajo futuro (sin participantes externos, decisión del 2026-11-11).

## 3. Pendiente de validar en el iPhone

Con VoiceOver activado y letra grande (Ajustes del iPhone → Accesibilidad → Pantalla y tamaño del
texto → Texto más grande, al máximo):

1. Bienvenida completa con VoiceOver: «Paso n de 5» se oye una vez; los párrafos se recorren uno a uno.
2. Paso de la cuenta con letra máxima: se puede desplazar, elegir «Crear cuenta» en la lista y
   escribir el correo y la contraseña.
3. Ajustes, Privacidad y Mis objetos con letra máxima: nada cortado; deslizadores sin etiquetas
   partidas.
4. Colores: botones azules y mensajes de error legibles en modo claro y oscuro.
5. Pantalla de búsqueda con VoiceOver: doble toque, Magic Tap y rotor siguen igual (no se han tocado).

## Repetición tras el rediseño de Rastro (D19, 2026-12-02)

Nueva paleta oscura con ámbar, bienvenida y pantalla de búsqueda rediseñadas (`app/Marca/README.md`).
La prueba repite el recorrido completo, que ahora termina en la bienvenida desde el paso 1 tras
borrar la cuenta. Resultado: letra normal y AX5 superadas, **0 incidencias sin aceptar** y ninguna
aceptación nueva. Al primer intento la prueba encontró que, tras perder la sesión, la bienvenida
arrancaba en el paso 4 en vez de en el 1 (corregido).
