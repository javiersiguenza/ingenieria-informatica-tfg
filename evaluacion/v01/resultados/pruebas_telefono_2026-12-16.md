# Pruebas en el teléfono del 2026-12-16

Proyecto desarrollado como parte del **Trabajo de Fin de Estudios del Grado en Ingeniería
Informática de UNIR**.

iPhone 14 Pro Max conectado por cable al Mac, aplicación compilada desde el commit `617382c`. Los
datos de cada búsqueda salen del registro local de métricas de la aplicación
(`Library/Application Support/Metricas/metricas.store`, copiado con `devicectl`) y, cuando se
enviaron, de la tabla `sesion_busqueda` de la plataforma. La captura de red no se versiona.

## 1. Búsquedas del tramo final (escenario 1, ojos cerrados)

| Hora (UTC) | Objeto | Resultado | Duración | Objeto al empezar |
|---|---|---|---|---|
| 14:38:26 | ratón | encontrado | 69,3 s | visible, 0,21 m |
| 14:39:46 | taza | encontrado | 15,1 s | visible, 0,29 m |
| 14:41:34 | ratón | encontrado | 9,3 s | visible, 0,81 m |
| 14:41:55 | taza | encontrado | 6,0 s | visible, 0,76 m |

En las cuatro el objeto se localiza en menos de 0,4 s: miden el tramo final del guiado, no una
búsqueda completa. La primera incluye 29,4 s de la primera comprobación con el modelo de visión tras
instalar (shaders sin compilar); en las demás tarda 1,6–4,8 s. En la tercera, aviso de la mesa de
precaución (0,52 m) a peligro (0,49 m) y un «no» del modelo de visión ante el ratón real, tras el
que la aplicación vuelve a guiar hacia él en 0,7 s. Latencia total por búsqueda: mediana 98,5–165,1
ms, percentil 95 161,2–315,8 ms (dos de cuatro por encima de 200 ms).

## 2. Tráfico de red durante la búsqueda (RNF-01)

Captura con `rvictl` (interfaz `rvi0`) y `tcpdump -P` durante unos 3 minutos con cuatro búsquedas,
dos de ellas de objetos fuera del diccionario (traducción). Tráfico por proceso del iPhone, según los
metadatos de proceso de la captura:

| Proceso | Enviado | Recibido | Destinos |
|---|---|---|---|
| BuscaObjetos (la aplicación) | 33,2 KB | 27,4 KB | solo las dos IP de Cloudflare de `tfg.javiersiguenza.com` |
| translationd (sistema) | 6,6 KB | 13,8 KB | servidores de Apple (17.0.0.0/8) |
| resto | — | — | procesos del sistema sin relación con la aplicación (AirPlay, mDNS, iCloud, correo) |

La aplicación solo envía los lotes de métricas. Un único fotograma en JPEG supera los 100 KB, así que
el volumen descarta el envío de imágenes o audio. El tráfico de `translationd` es cifrado y del
sistema; la traducción se ejecuta en el dispositivo.

## 3. Modo avión (RNF-02)

| Hora (UTC) | Condición | Objeto | Resultado | Estado tras la búsqueda | Recibida en el servidor |
|---|---|---|---|---|---|
| 15:01:45 | modo avión | ratón | encontrado, 4,7 s, 16,1 fps | pendiente | 15:03:59 |
| 15:03:51 | con red | ratón | encontrado, 5,8 s | enviada | 15:03:59 |

Con la sesión iniciada y sin red, la búsqueda funciona entera (voz, detector y comprobación con el
modelo de visión), queda en cola y se envía en el primer lote al volver la red.

## 4. Fallo seguro (RF-06)

Una búsqueda (15:04:55 UTC, 26,8 s) tapando la cámara con la mano dos veces y apuntando al suelo dos
veces. Avisos registrados: desconocido (9,6 s), peligro a 0,23 m (13,1 s) y alternancia de
desconocido y peligro con la mesa a 0,12–0,13 m (18,0–18,7 s). Ningún aviso distinto de peligro o
desconocido. El registro guarda solo los cambios de aviso, así que las cuatro pruebas no se pueden
separar una a una; lo oído coincide según el autor.

## 5. Reconocimiento de voz (RF-01)

Quince frases del banco de `ConsultaTests/Recursos/banco_frases_voz.json` sin atributos, dichas en
voz alta por el autor en una habitación tranquila, con cancelación inmediata. Las 15 arrancaron la
búsqueda del objeto correcto, en orden: glasses, keys, mobile phone, wallet, remote control,
wristwatch, headphones, handbag, bottle, computer mouse, scissors, book, wallet («monedero»),
drinking glass y toothbrush. Limitaciones: un solo hablante que conoce las frases, sin ruido y sin
atributos ni objetos fuera del diccionario.
