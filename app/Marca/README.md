# Rastro — identidad visual

<!-- TFG — Grado en Ingeniería Informática, UNIR · Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only -->

La app se llama **Rastro** desde el 2026-12-02. El proyecto de Xcode, el
paquete Swift y el identificador del paquete siguen siendo `BuscaObjetos`: cambiarlos rompería la
instalación del iPhone, el llavero y las métricas ya guardadas, y no aporta nada al usuario.

![Icono](icono_rastro.png)

## Nombre

- Corto, en español y sin tildes: se dice bien a Siri («Oye Siri, abre Rastro») y VoiceOver lo
  pronuncia sin ambigüedad.
- Describe lo que hace la app: seguir el rastro hasta el objeto.
- Descartados: *Aquí* (choca con frases normales al hablar con Siri), *Pista* (demasiado genérico),
  *Tacto* (deja fuera la voz y el sonido).

## Logo e icono

Un rastro de tres puntos que crece hasta un objetivo: lo mismo que siente el usuario, pulsos que se
aceleran al acercarse. La geometría está en `generar_icono.swift` (lienzo de 1024) y la repite
`LogoRastro` en la app (`Interfaz/Marca.swift`).

```bash
swift app/Marca/generar_icono.swift   # regenera el icono, sus variantes y la marca del arranque
```

Genera las tres variantes de iOS 18 (normal, oscura y tintada) en
`BuscaObjetos/Assets.xcassets/AppIcon.appiconset`, la marca de la pantalla de arranque y
`icono_rastro.png` (con esquinas, para la memoria).

## Color

La app es siempre oscura. Amarillo sobre casi negro es la combinación que más usan las personas con
baja visión, y la pantalla de búsqueda tiene la cámara de fondo.

| Nombre | Hex | Significado |
|---|---|---|
| Tinta | `#0B1020` | Fondo |
| Superficie | `#161D33` | Filas y tarjetas |
| Elevada | `#1F2842` | Controles sobre una superficie |
| Ámbar | `#FFD23F` | Acción principal, búsqueda en marcha |
| Menta | `#3DDCB4` | «Lo veo» (el detector ve el objeto ahora) |
| Gris | `#9AA3BD` | «Lo recuerdo» (se guía con el ancla 3D) |
| Coral | `#FF7A6E` | Peligro y errores |
| Texto secundario | `#C3C9DD` | Explicaciones |
| Texto de apoyo | `#A9B0C7` | Encabezados y pies de los formularios |

El color nunca es la única pista (WCAG 2.2, 1.4.1): cada estado lleva también una palabra, un icono
y su vibración.

### Contraste (WCAG 2.2, 1.4.3 y 1.4.11)

Calculado con la fórmula de luminancia relativa de WCAG. Mínimo exigido: 4,5:1 para texto normal y
3:1 para texto grande y elementos gráficos.

| Primer plano | sobre Tinta | sobre Superficie | sobre Elevada |
|---|---|---|---|
| Blanco | 18,9 | 16,7 | 14,6 |
| Texto secundario | 11,5 | 10,1 | 8,8 |
| Texto de apoyo | 8,8 | 7,7 | 6,7 |
| Ámbar | 13,1 | 11,6 | 10,1 |
| Menta | 10,9 | 9,6 | 8,4 |
| Coral | 7,4 | 6,6 | 5,7 |
| Gris | 7,5 | 6,6 | 5,8 |

Texto tinta sobre ámbar (botón principal): 13,1:1; sobre menta, 10,9:1; sobre coral, 7,4:1.
Con «Aumentar contraste» el texto secundario y el de apoyo se aclaran.

## Tipografía y movimiento

- Letra del sistema en su variante redondeada (`fontDesign(.rounded)`): misma legibilidad y Dynamic
  Type que SF Pro, con un carácter más cercano.
- Las animaciones (anillos de pulso, logo, transiciones entre pasos) son decorativas, están ocultas a
  VoiceOver y se detienen con «Reducir movimiento» (WCAG 2.2, 2.3.3).
- Con letra de accesibilidad (AX1–AX5) las ilustraciones y los iconos de las filas se ocultan para
  dejar la pantalla al texto.

## Firma háptica

Tres toques que se intensifican (`FirmaHaptica`): suena al abrir la bienvenida y al terminarla. Es la
parte de la marca que percibe un usuario ciego.
