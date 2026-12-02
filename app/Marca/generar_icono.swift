// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Icono de Rastro (2026-12-02). Genera las tres variantes que pide iOS 18 (normal, oscura y
// tintada) a 1024 × 1024 px en el catálogo de recursos de la app, y una versión con esquinas
// redondeadas para la memoria. El motivo es el mismo que la guía: un rastro de puntos que crece
// hasta un objetivo, como los pulsos que se aceleran al acercarse.
//
//   swift app/Marca/generar_icono.swift
//
// Geometría en un lienzo de 1024; la misma que dibuja LogoRastro en la app (Interfaz/Marca.swift).

import AppKit
import CoreGraphics

let lado = 1024
let tinta = CGColor(srgbRed: 0x0B / 255, green: 0x10 / 255, blue: 0x20 / 255, alpha: 1)
let tintaClara = CGColor(srgbRed: 0x1C / 255, green: 0x26 / 255, blue: 0x4A / 255, alpha: 1)
let ambar = CGColor(srgbRed: 1, green: 0xD2 / 255, blue: 0x3F / 255, alpha: 1)

/// Puntos del rastro (centro y radio en coordenadas con el origen arriba) y opacidad.
let rastro: [(x: CGFloat, y: CGFloat, r: CGFloat, a: CGFloat)] = [
    (226, 790, 40, 0.42), (360, 672, 52, 0.64), (492, 556, 64, 0.86),
]
let objetivo = (x: CGFloat(706), y: CGFloat(338), anillo: CGFloat(140), grosor: CGFloat(42), centro: CGFloat(58))

enum Variante { case normal, oscura, tintada, memoria }

func dibujar(_ variante: Variante) -> CGImage {
    let ctx = CGContext(data: nil, width: lado, height: lado, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Origen arriba a la izquierda, como en SwiftUI.
    ctx.translateBy(x: 0, y: CGFloat(lado))
    ctx.scaleBy(x: 1, y: -1)
    let todo = CGRect(x: 0, y: 0, width: lado, height: lado)

    switch variante {
    case .normal, .memoria:
        if variante == .memoria {
            ctx.addPath(CGPath(roundedRect: todo, cornerWidth: 230, cornerHeight: 230, transform: nil))
            ctx.clip()
        }
        let degradado = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                   colors: [tintaClara, tinta] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(degradado, start: CGPoint(x: 820, y: 80), end: CGPoint(x: 200, y: 1000),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    case .oscura, .tintada:
        break  // iOS pone el fondo
    }

    // En la tintada iOS colorea según la luminancia: blanco con las mismas opacidades.
    let color: CGColor = variante == .tintada ? CGColor(gray: 1, alpha: 1) : ambar
    for p in rastro {
        ctx.setFillColor(color.copy(alpha: p.a)!)
        ctx.fillEllipse(in: CGRect(x: p.x - p.r, y: p.y - p.r, width: 2 * p.r, height: 2 * p.r))
    }
    ctx.setStrokeColor(color)
    ctx.setLineWidth(objetivo.grosor)
    let a = objetivo.anillo
    ctx.strokeEllipse(in: CGRect(x: objetivo.x - a, y: objetivo.y - a, width: 2 * a, height: 2 * a))
    ctx.setFillColor(color)
    let c = objetivo.centro
    ctx.fillEllipse(in: CGRect(x: objetivo.x - c, y: objetivo.y - c, width: 2 * c, height: 2 * c))
    return ctx.makeImage()!
}

func guardar(_ imagen: CGImage, _ ruta: String, opaca: Bool) {
    var img = imagen
    if opaca {  // App Store y Xcode rechazan el icono principal con canal alfa
        let ctx = CGContext(data: nil, width: lado, height: lado, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(imagen, in: CGRect(x: 0, y: 0, width: lado, height: lado))
        img = ctx.makeImage()!
    }
    let rep = NSBitmapImageRep(cgImage: img)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ruta))
    print("→", ruta)
}

let raiz = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().path
let iconos = "\(raiz)/BuscaObjetos/Assets.xcassets/AppIcon.appiconset"
try! FileManager.default.createDirectory(atPath: iconos, withIntermediateDirectories: true)
guardar(dibujar(.normal), "\(iconos)/icono.png", opaca: true)
guardar(dibujar(.oscura), "\(iconos)/icono-oscuro.png", opaca: false)
guardar(dibujar(.tintada), "\(iconos)/icono-tintado.png", opaca: false)
guardar(dibujar(.memoria), "\(raiz)/Marca/icono_rastro.png", opaca: false)

// Marca sola para la pantalla de arranque: 360 px declarados a 3x (120 pt), sobre el color Tinta.
let marca = "\(raiz)/BuscaObjetos/Assets.xcassets/MarcaRastro.imageset"
try! FileManager.default.createDirectory(atPath: marca, withIntermediateDirectories: true)
let pequena = CGContext(data: nil, width: 360, height: 360, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
pequena.interpolationQuality = .high
pequena.draw(dibujar(.oscura), in: CGRect(x: 0, y: 0, width: 360, height: 360))
try! NSBitmapImageRep(cgImage: pequena.makeImage()!).representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: "\(marca)/marca@3x.png"))
print("→", "\(marca)/marca@3x.png")
