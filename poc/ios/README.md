# App iOS de la prueba de concepto — aviso de obstáculos

Proyecto desarrollado como parte del Trabajo de Fin de Estudios del Grado en Ingeniería
Informática de UNIR.

Detecta obstáculos delante del usuario con el LiDAR (ARKit), los clasifica con los planos de ARKit
(mesa, asiento, pared, puerta, ventana) y avisa con vibración (Core Haptics) y voz.

## Lógica

1. Cada 0,1 s se lee el mapa de profundidad del LiDAR (256×192) y su confianza.
2. Cada píxel con confianza media o alta se proyecta a 3D (intrínsecos de cámara + pose de ARKit).
3. Se conservan los puntos de un "pasillo" de 70 cm de ancho delante del usuario, por encima del
   suelo (+8 cm) y por debajo de la cabeza (+30 cm sobre la cámara).
4. La distancia del obstáculo es el percentil 5 de la distancia frontal (robusto al ruido).
5. < 1,0 m → precaución; < 0,5 m → peligro. Vibración cada 0,08–0,5 s según la distancia.
6. Un rayo de ARKit hacia el obstáculo devuelve la clase del plano que atraviesa.

## Ejecutar

```bash
brew install xcodegen
xcodegen generate
open BuscaObjetosPoC.xcodeproj
```

En Xcode: elegir el iPhone conectado como destino y pulsar Run (⌘R).
