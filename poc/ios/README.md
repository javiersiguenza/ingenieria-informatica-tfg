# App iOS de la prueba de concepto — búsqueda de objetos y aviso de obstáculos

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

## Búsqueda de objetos

1. El usuario elige el objeto en un menú (15 objetos del diccionario `Sources/consultas.json`, con el
   vector de CLIP precalculado en el Mac con `poc/scripts/05_vectores_consultas.py`).
2. Cada fotograma de la cámara pasa por YOLO-World v2 S en Core ML (Vision, letterbox a 640×640),
   con el vector de la consulta como segunda entrada. Si el detector está ocupado, el fotograma se descarta.
3. Se toma la caja con mayor puntuación (umbral 0,20), se dibuja en pantalla y se mide su distancia con
   la mediana de profundidad LiDAR en una ventana 5×5 alrededor del centro.
4. Aviso por voz cada 3 s como mínimo ("Gafas, a tu derecha, a 80 centímetros"), salvo que haya un
   obstáculo en nivel de peligro, que tiene prioridad.

El modelo `poc/models/yolov8s-worldv2-texto.mlpackage` no se versiona: se genera con
`poc/scripts/02_export_texto_dinamico.py` antes de compilar.

## Ejecutar

```bash
brew install xcodegen
xcodegen generate
open BuscaObjetosPoC.xcodeproj
```

En Xcode: elegir el iPhone conectado como destino y pulsar Run (⌘R).
