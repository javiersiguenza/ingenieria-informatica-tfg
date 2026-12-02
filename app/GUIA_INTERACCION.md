<!-- TFG — Grado en Ingeniería Informática, UNIR · Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only -->
# Guía de interacción sin vista (D18)

Cómo se usa la app sin mirar la pantalla y qué reglas debe seguir cualquier pantalla nueva
(cuenta, D13; privacidad, D16; auditoría final, D11, en `AUDITORIA_ACCESIBILIDAD.md`). Los gestos concretos
se validan en el iPhone, con VoiceOver y con la cortina de pantalla.

## 1. Principios

1. **Toda la pantalla principal es una única zona táctil.** No hay que encontrar ningún botón: se
   usa con el pulgar de la mano que sujeta el móvil apuntando hacia delante.
2. **Con VoiceOver, los gestos de VoiceOver; sin él, pocos gestos fijos.** Revisión del 2026-11-19:
   se descartó el *uso directo* porque captura los gestos de VoiceOver y el usuario no puede salir
   deslizando. Con VoiceOver la zona es un elemento normal: doble toque = hablar, Magic Tap = hablar
   o confirmar, rotor de acciones = el resto. Los toques que empiezan a menos de 28 pt de los lados
   se ignoran (son los dedos que sujetan el móvil).
3. **Ningún gesto se queda en silencio.** Si un gesto no vale en ese momento, la app dice por qué.
4. **Nada importante ocurre por accidente.** «Lo tengo» exige mantener pulsado (o responder a la
   pregunta «¿Lo tienes?»); cancelar se confirma siempre por voz; borrar la cuenta pide confirmación.
5. **Una sola voz.** Sin VoiceOver habla la app (velocidad de los Ajustes); con VoiceOver las frases
   se entregan a VoiceOver como anuncios, con su voz y velocidad (peligro = prioridad alta, novedad
   = normal, rutina = baja). Con el micrófono abierto no habla nadie.
6. **Lo visual es solo apoyo.** Estado en letra grande y alto contraste para quien ve poco; la caja
   del detector y el diagnóstico están en el *modo de pruebas* (Ajustes → Desarrollo).

## 2. Gestos de la pantalla principal

### Con VoiceOver

| Gesto de VoiceOver | Acción |
|---|---|
| Doble toque sobre la zona de búsqueda | Hablar (o cortar la escucha) |
| Magic Tap (doble toque con dos dedos), desde cualquier sitio | Hablar (siempre; también tras «¿Lo tienes?») |
| Rotor de acciones (deslizar arriba o abajo sobre la zona) | «Lo tengo», «Cancelar la búsqueda», «¿Es esto?», «¿Qué hay delante?», «¿Dónde está?», «Ayuda» |
| Deslizar a derecha o izquierda | Lo normal de VoiceOver: zona de búsqueda ⇄ botón «Ajustes» |

### Sin VoiceOver (pruebas con los ojos vendados o quien no lo use)

| Gesto (un dedo, lejos de los lados) | Acción | Si no vale ahora |
|---|---|---|
| Doble toque | Hablar: «¿dónde están mis gafas?», «cancela», «¿es esto?»… Con el micrófono abierto, lo corta | — |
| Doble toque tras «¿Lo tienes?» | Hablar, para responder «sí», «todavía no» o «no es esto» (revisión del 2026-11-19: antes confirmaba, y un doble toque para decir «no es esto» terminaba la búsqueda) | — |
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

Con VoiceOver la zona se llama «Zona de búsqueda» y su valor es el resumen del estado. El único otro
elemento es el botón «Ajustes» (esquina superior derecha, 56 × 56 pt). Al abrir la app, VoiceOver se
coloca en la zona. La ayuda se adapta: con VoiceOver explica doble toque, Magic Tap y rotor.

## 2b. Bienvenida y cuenta obligatoria (2026-11-19)

Antes de usar la app hay que completar una bienvenida de cinco pasos y tener la sesión iniciada.
Pasos: 1 qué hace la app · 2 cómo se usa, con una zona de práctica del
gesto principal · 3 permisos (cámara, micrófono, reconocimiento de voz), explicados antes del diálogo
del sistema y con el resultado dicho en voz alta · 4 cuenta (iniciar sesión o crear cuenta; sin
sesión no hay botón de continuar) · 5 consejos para sujetar el móvil y empezar.

- Un paso por pantalla; «Paso n de 5» y título como encabezado; VoiceOver se coloca en el título al
  cambiar de paso. Sin VoiceOver la app lee cada paso en voz alta.
- Botón principal grande, a todo el ancho y siempre abajo; «Atrás» arriba. No se desliza entre pasos.
- Si se cierra la sesión o se borra la cuenta, la app vuelve directamente al paso de la cuenta.
- Tras entrar una vez, la app funciona sin conexión: no se bloquea por no poder refrescar la sesión.
  Solo vuelve a pedir la cuenta si el servidor rechaza la sesión (caducada o revocada).
- En versiones sin servidor configurado (hasta S06) el paso de la cuenta lo explica y deja continuar.
- Sin VoiceOver no se puede escribir el correo sin ver: el paso lo dice y propone activarlo con Siri. La pantalla no se apaga sola mientras la app está abierta (la cámara y el aviso de
obstáculos trabajan todo el tiempo); con la cortina de pantalla se ve negra pero sigue funcionando.

## 2c. Cuando la app se equivoca de objeto (2026-11-19)

El detector puede confundir objetos parecidos (una funda blanca de auriculares puntuó hasta 0,72
como «ratón»). La verificación natural de una persona ciega es el tacto, y la app se apoya en ella:

- **«No» / «todavía no»** a «¿Lo tienes?»: aún no lo tiene en la mano; la app sigue guiando al mismo sitio.
- **«No es esto» / «ese no es» / «es otra cosa»** (también en el rotor: «No es esto»): lo que toca no es
  el objeto. La app descarta ese punto 3D (las detecciones a menos de 15 cm se ignoran durante la
  búsqueda), olvida el ancla y vuelve a buscar exigiendo otra vez lo de localizar.
- Tras el **primer** rechazo de una búsqueda sin descripción, sugiere una vez: «Si me dices cómo es,
  lo distinguiré mejor: su tamaño, su material o su forma, y el color si lo sabes». El color nunca se
  da por sabido. Si el usuario describe el objeto con la búsqueda en marcha, los sitios descartados se
  conservan; una búsqueda nueva empieza sin ninguno.
- Si la búsqueda acaba de terminar como encontrada (por error), «no es esto» en los 30 s siguientes la
  retoma con ese sitio descartado («Vale, ese no era. Retomo la búsqueda de…»).
- **Comprobación automática al localizar** (2026-11-19; Ajustes → Búsqueda → «Comprobar lo que
  encuentra», activada por defecto): la primera vez que localiza el objeto en un sitio, la app dice
  «Creo que lo veo. Lo compruebo, un momento» y pregunta al modelo de visión (~1,4 s; la primera vez,
  5–7 s al preparar el modelo). «Sí» → «Sí, parece ratón, a tu derecha» y guía. «No sé» → guía
  avisando de que no está seguro. «No» → «He visto algo, pero no parece ratón. Sigo buscando en otro
  sitio» y aparta ese sitio 20 s; si no encuentra otra cosa, vuelve a él («puede que sí sea ratón») y
  al llegar avisa de que lo compruebe con la mano. El modelo no descarta en firme porque rechaza el
  14 % de los objetos reales (evaluación de D14); así un error suyo cuesta segundos, no la búsqueda.

## 2d. «Lo veo» frente a «lo recuerdo» (2026-11-19)

La app guía también con el punto 3D donde vio el objeto (D08), pero nunca lo presenta como si lo
estuviera viendo:

- **Viéndolo:** «Ratón, a tu derecha, a 40 centímetros»; en pantalla, fondo verde con nombre y distancia.
- **Recordándolo** (más de 1 s sin verlo; un parpadeo del detector no cuenta): «No lo veo ahora. Lo vi a
  tu derecha, a 40 centímetros»; en pantalla, fondo gris: «No lo veo · lo vi hace N s». Un toque dice
  desde cuándo. Si el recuerdo lo sitúa al alcance: «Debería estar delante», no «Lo tienes delante».
- **La memoria depende de la confianza:** si solo lo vio un instante (menos de 10 medidas) se olvida a
  los 3 s; si lo vio de forma sostenida, hasta 15 s fuera de la imagen (RF-03) o 4 s si debería verse.
- **Modo de pruebas:** la cámara capta ~19 % más por cada lado de lo que enseña la pantalla; si la
  detección cae ahí se marca en el borde («fuera de pantalla»).

## 2e. Objetos con nombre propio (D13, 2026-11-23)

- **Guardar sin escribir:** con una búsqueda en marcha (o recién encontrada), «guárdalo como mis gafas
  de leer» → «Guardado. La próxima vez di: busca mis gafas de leer». Sin búsqueda, explica cómo.
- **Buscar:** «¿dónde están mis gafas de leer?», como cualquier otro objeto.
- **Ajustes → Mis objetos:** lista, añadir, cambiar y borrar (con confirmación). Los campos no usan
  autocorrección (cambiaba las palabras sin que se notase al dictar o escribir sin ver).
- No se admiten nombres que se confundan con una orden («sí», «cancela», «no es esto»).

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
7. Contraste ≥ 4,5:1 (WCAG 2.2, 1.4.3) y objetivos táctiles ≥ 44 × 44 pt. Usar solo los colores de
   `Estilo` (paleta de Rastro, medida en `Marca/README.md`): `FormularioRastro` en vez de `Form`,
   `.textoDeApoyo()` en encabezados y pies, `FilaConValor`, `MensajeDeError`, `EstiloBotonPrincipal`
   y `Estilo.error` en botones de borrar. El color nunca es la única pista; lo decorativo va oculto a
   VoiceOver y se para con «Reducir movimiento».
8. Probar con la letra más grande de accesibilidad: todo texto largo dentro de algo desplazable,
   nada importante encima de un formulario (va dentro, como primera sección) y sin controles que
   no crezcan (el segmentado pasa a lista). `scripts/auditar_accesibilidad.sh` lo comprueba; cada
   pantalla nueva se añade a su recorrido.
8. Probar cada pantalla con VoiceOver y con la cortina de pantalla antes de darla por hecha.
9. Textos informativos de datos personales (D16) en dos capas: un resumen corto junto al botón que
   inicia el tratamiento y el texto completo a un toque, con cada apartado como encabezado (rotor →
   Encabezados). Un consentimiento solo se da con un botón explícito («Aceptar y activar…»); cerrar
   sin elegir equivale a no aceptar, y retirarlo debe costar lo mismo que darlo (un interruptor).
   Los textos viven en `Datos/TextoDePrivacidad.swift`, no en las vistas.

## 6. Limitaciones conocidas (a comprobar en el iPhone y en V05)

- No se ha validado con personas ciegas: el diseño sigue las pautas de VoiceOver y WCAG 2.2.
- Con VoiceOver, las frases de rutina tienen prioridad baja y VoiceOver puede descartarlas si está
  hablando; el árbitro las repite a los pocos segundos.
- El toque simple espera un instante (~0,3 s) para descartar que sea doble.
- La app no sabe cuándo termina un anuncio de VoiceOver salvo por su notificación: el tono de
  guiado puede no atenuarse en algún anuncio.
