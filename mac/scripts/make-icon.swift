#!/usr/bin/env swift
// Рисует значок программы (три панели с окнами) во все размеры набора AppIcon и пишет Contents.json.
//
//   swift mac/scripts/make-icon.swift mac/App/Assets.xcassets/AppIcon.appiconset
//
// Только рисует картинки в указанную папку: окон не открывает, экран и клавиатуру не трогает. Результат лежит в git
// (App/Assets.xcassets), скрипт нужен, чтобы значок можно было перерисовать.
import AppKit
import Foundation

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("нужен один аргумент — папка AppIcon.appiconset\n".utf8))
    exit(2)
}
let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// Рисует значок на холсте 1024×1024 (сетка macOS: плитка 824×824 по центру, поля под тень).
func draw(in context: CGContext) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)

    // Тень плитки.
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: color(0x0B1033, 0.45))
    context.addPath(tilePath)
    context.setFillColor(color(0x2A2F9E))
    context.fillPath()
    context.restoreGState()

    // Фон: от яркого синего сверху к глубокому фиолетовому снизу.
    context.saveGState()
    context.addPath(tilePath)
    context.clip()
    let background = CGGradient(
        colorsSpace: space, colors: [color(0x5B7BFF), color(0x3A3FCB), color(0x23247F)] as CFArray, locations: [0, 0.55, 1])!
    context.drawLinearGradient(background, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // Блик сверху.
    let glow = CGGradient(colorsSpace: space, colors: [color(0xFFFFFF, 0.28), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    context.drawRadialGradient(
        glow, startCenter: CGPoint(x: 400, y: 880), startRadius: 0, endCenter: CGPoint(x: 400, y: 880), endRadius: 520, options: [])
    context.restoreGState()

    // Три панели: левая и средняя одного размера, правая крупнее и чуть выше (как у владельца).
    struct Panel {
        var frame: CGRect
        var window: UInt32
    }
    let panels = [
        Panel(frame: CGRect(x: 168, y: 442, width: 216, height: 160), window: 0xFF9F45),
        Panel(frame: CGRect(x: 402, y: 442, width: 216, height: 160), window: 0x6E8BFF),
        Panel(frame: CGRect(x: 636, y: 466, width: 232, height: 188), window: 0x3DD68C),
    ]
    for panel in panels {
        let body = CGPath(roundedRect: panel.frame, cornerWidth: 26, cornerHeight: 26, transform: nil)
        // Тень панели.
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -8), blur: 16, color: color(0x0B1033, 0.35))
        context.addPath(body)
        context.setFillColor(color(0xFFFFFF, 0.96))
        context.fillPath()
        context.restoreGState()
        // Окно внутри панели.
        let inset = panel.frame.insetBy(dx: 26, dy: 24)
        let window = CGRect(x: inset.minX, y: inset.minY + inset.height * 0.18, width: inset.width * 0.72, height: inset.height * 0.82)
        context.addPath(CGPath(roundedRect: window, cornerWidth: 12, cornerHeight: 12, transform: nil))
        context.setFillColor(color(panel.window))
        context.fillPath()
        // Маленькое второе окно: как «окна расставлены».
        let small = CGRect(x: window.maxX + 10, y: inset.minY + inset.height * 0.52, width: inset.maxX - window.maxX - 10, height: inset.height * 0.48)
        context.addPath(CGPath(roundedRect: small, cornerWidth: 9, cornerHeight: 9, transform: nil))
        context.setFillColor(color(0xC9D0F5))
        context.fillPath()
    }

    // Подставка: тонкая планка под панелями — «один стол».
    let base = CGRect(x: 228, y: 380, width: 568, height: 28)
    context.addPath(CGPath(roundedRect: base, cornerWidth: 13, cornerHeight: 13, transform: nil))
    context.setFillColor(color(0xFFFFFF, 0.55))
    context.fillPath()
}

func png(size: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let context = NSGraphicsContext.current!.cgContext
    context.interpolationQuality = .high
    context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    draw(in: context)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

// Размеры набора macOS: (точки, масштаб) → пиксели.
let entries: [(points: Int, scale: Int)] = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
var images: [[String: String]] = []
for entry in entries {
    let pixels = entry.points * entry.scale
    let name = "icon_\(entry.points)x\(entry.points)@\(entry.scale)x.png"
    try png(size: pixels).write(to: outDir.appending(path: name))
    images.append(["idiom": "mac", "size": "\(entry.points)x\(entry.points)", "scale": "\(entry.scale)x", "filename": name])
}
let contents: [String: Any] = ["images": images, "info": ["version": 1, "author": "xcode"]]
let data = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try data.write(to: outDir.appending(path: "Contents.json"))
print("значок записан: \(entries.count) картинок в \(outDir.path)")
