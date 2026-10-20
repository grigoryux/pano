#!/usr/bin/env swift
// Рисует значок программы во все размеры набора AppIcon и пишет Contents.json: белая «p» из логотипа владельца (`PANO.svg`) на ровной
// тёмной плитке по сетке значков macOS. Без градиентов и бликов (решение владельца 20.10.2026: «градиенты ненавижу»; значок —
// «буква p из логотипа на тёмном»).
//
//   swift mac/scripts/make-icon.swift mac/App/Assets.xcassets/AppIcon.appiconset
//
// Только рисует картинки в указанную папку: окон не открывает, экран и клавиатуру не трогает. Результат лежит в git
// (App/Assets.xcassets), скрипт нужен, чтобы значок можно было перерисовать. Контур «p» — тот же, что в
// `MonitorDesign/Brand/PanoLogo.swift` (первые два контура файла: буква с выносным элементом и её «дырка»).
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

/// «p» из `PANO.svg`: поле 635×861, строчная высота 0…636, выносной элемент до 861 (ось Y вниз, как в SVG).
let letterP = """
M317 0C493 0 635 143 635 318C635 493 493 636 317 636C317 636 317 636 316 636C193 635 123 553 123 553H116V861H0V318C0 143 142 0 317 0Z\
M317 519C428 519 519 429 519 318C519 207 428 117 317 117C206 117 116 207 116 318C116 429 206 519 317 519Z
"""

/// Разбор пути SVG: только абсолютные M, C, H, V, Z — то, что есть в файле логотипа.
func svgPath(_ data: String, transform: CGAffineTransform) -> CGPath {
    let path = CGMutablePath()
    var numbers: [CGFloat] = []
    var command: Character?
    var current = CGPoint.zero
    var start = CGPoint.zero
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y).applying(transform) }
    func flush() {
        guard let command else { return }
        switch command {
        case "M":
            current = CGPoint(x: numbers[0], y: numbers[1])
            start = current
            path.move(to: point(current.x, current.y))
        case "H":
            for x in numbers {
                current = CGPoint(x: x, y: current.y)
                path.addLine(to: point(current.x, current.y))
            }
        case "V":
            for y in numbers {
                current = CGPoint(x: current.x, y: y)
                path.addLine(to: point(current.x, current.y))
            }
        case "C":
            var index = 0
            while index + 5 < numbers.count {
                current = CGPoint(x: numbers[index + 4], y: numbers[index + 5])
                path.addCurve(
                    to: point(current.x, current.y),
                    control1: point(numbers[index], numbers[index + 1]),
                    control2: point(numbers[index + 2], numbers[index + 3]))
                index += 6
            }
        case "Z":
            path.closeSubpath()
            current = start
        default:
            break
        }
    }
    var token = ""
    func pushToken() {
        if let value = Double(token) { numbers.append(CGFloat(value)) }
        token = ""
    }
    for character in data {
        if character.isLetter {
            pushToken()
            flush()
            command = character
            numbers = []
        } else if character == " " || character == "\n" {
            pushToken()
        } else {
            token.append(character)
        }
    }
    pushToken()
    flush()
    return path
}

/// Рисует значок на холсте 1024×1024 (сетка macOS: плитка 824×824 по центру, поля под тень; ось Y вверх). `pixelScale` — сколько
/// пикселей картинки приходится на точку холста: тень Core Graphics задаётся в пикселях и масштаб холста на неё не действует
/// (без поправки у значков 16–64 тень заливала поля целиком и рисовала вокруг плитки серый квадрат).
func draw(in context: CGContext, pixelScale: CGFloat) {
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)

    // Плитка: ровный тёмный (как тёмные значки системы), мягкая тень под ней.
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12 * pixelScale), blur: 26 * pixelScale, color: color(0x000000, 0.35))
    context.addPath(tilePath)
    context.setFillColor(color(0x1D1D1F))
    context.fillPath()
    context.restoreGState()
    // Тонкий край, чтобы тёмная плитка не тонула на тёмном Dock.
    context.addPath(CGPath(roundedRect: tile.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 184.5, cornerHeight: 184.5, transform: nil))
    context.setStrokeColor(color(0xFFFFFF, 0.10))
    context.setLineWidth(3)
    context.strokePath()

    // «p»: высота буквы с выносным элементом — 62 % плитки; кругляш буквы (строчная высота) по центру плитки чуть выше середины,
    // выносной элемент уходит вниз, как у настоящей буквы.
    let scale: CGFloat = 0.62 * tile.height / 861
    let bowlCenter = CGPoint(x: 512, y: 512 + 36)
    let top = bowlCenter.y + 318 * scale  // строчная высота 0…636, центр кругляша — 318
    let left = bowlCenter.x - 317 * scale  // центр кругляша по горизонтали — 317
    let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: left, ty: top)
    context.addPath(svgPath(letterP, transform: transform))
    context.setFillColor(color(0xFFFFFF))
    context.fillPath(using: .winding)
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
    context.setShouldAntialias(true)
    context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    draw(in: context, pixelScale: CGFloat(size) / 1024)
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
