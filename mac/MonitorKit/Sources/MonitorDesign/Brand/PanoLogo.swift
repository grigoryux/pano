import CoreGraphics
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Логотип PANO — слово «pano» из файла владельца (`PANO.svg`, 2790×861, один контур). Контур перенесён как есть — те же
// команды пути, что в файле, без перерисовки, — и разбирается один раз. Цвет — `.primary`: белый в тёмной теме, чёрный
// в светлой (в файле он белый). Три цветных штриха и «PANO» разрядкой, что стояли раньше, ушли.
//
// Строчные буквы занимают высоту 0…636, у «p» выносной элемент до 861: выравнивать слово по строке нужно по высоте
// строчных (`xHeight`), иначе оно «всплывает» над соседями.
// ═══════════════════════════════════════════════════════════════════════════════

public enum PanoLogoGeometry {
    /// Поле рисунка в файле.
    public static let canvas = CGSize(width: 2790, height: 861)
    /// Высота строчных букв (без выносного элемента «p»).
    public static let xHeight: CGFloat = 636

    /// Буква «p»: внешний контур с выносным элементом и «дырка» буквы.
    static let p = """
    M317 0C493 0 635 143 635 318C635 493 493 636 317 636C317 636 317 636 316 636C193 635 123 553 123 553H116V861H0V318C0 143 142 0 317 0Z\
    M317 519C428 519 519 429 519 318C519 207 428 117 317 117C206 117 116 207 116 318C116 429 206 519 317 519Z
    """
    static let a = """
    M1022.77 0C1198.77 0 1340.77 143 1340.77 318V624H1224.77V553H1217.77C1217.77 553 1146.77 635 1024.77 636C1023.77 636 1023.77 636 \
    1022.77 636C847.773 636 705.773 493 705.773 318C705.773 143 847.773 0 1022.77 0Z\
    M1022.77 519C1133.77 519 1224.77 429 1224.77 318C1224.77 207 1133.77 117 1022.77 117C911.773 117 821.773 207 821.773 318C821.773 429 \
    911.773 519 1022.77 519Z
    """
    static let n = """
    M1752.55 5.99997C1928.55 5.99997 2070.55 149 2070.55 324V630H1954.55V324C1954.55 213 1863.55 123 1752.55 123C1641.55 123 1551.55 213 \
    1551.55 324V630H1435.55V324C1435.55 149 1577.55 5.99997 1752.55 5.99997Z
    """
    static let o = """
    M2471.02 0C2647.02 0 2789.02 143 2789.02 318C2789.02 493 2647.02 636 2471.02 636C2296.02 636 2154.02 493 2154.02 318C2154.02 143 \
    2296.02 0 2471.02 0Z\
    M2471.02 519C2582.02 519 2673.02 429 2673.02 318C2673.02 207 2582.02 117 2471.02 117C2360.02 117 2270.02 207 2270.02 318C2270.02 429 \
    2360.02 519 2471.02 519Z
    """

    /// Всё слово в координатах файла (ось Y вниз, как в SVG и в SwiftUI). `CGPath` не меняется после создания: делить его между
    /// потоками безопасно, хотя тип и не помечен `Sendable`.
    nonisolated(unsafe) public static let word: CGPath = SVGPathData.path(p + a + n + o)
    /// Одна «p» — знак для значка программы.
    nonisolated(unsafe) public static let mark: CGPath = SVGPathData.path(p)
}

/// Слово «pano». Вписывается в отведённое место с сохранением пропорций 2790:861 (по центру).
public struct PanoLogo: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        PanoLogoGeometry.fitted(PanoLogoGeometry.word, size: PanoLogoGeometry.canvas, in: rect)
    }
}

/// Знак «p» (для значка программы и мелких мест).
public struct PanoMark: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        PanoLogoGeometry.fitted(PanoLogoGeometry.mark, size: CGSize(width: 635, height: 861), in: rect)
    }
}

extension PanoLogoGeometry {
    static func fitted(_ path: CGPath, size: CGSize, in rect: CGRect) -> Path {
        guard rect.width > 0, rect.height > 0 else { return Path() }
        let scale = min(rect.width / size.width, rect.height / size.height)
        let offset = CGPoint(x: rect.midX - size.width * scale / 2, y: rect.midY - size.height * scale / 2)
        var transform = CGAffineTransform(translationX: offset.x, y: offset.y).scaledBy(x: scale, y: scale)
        return Path(path.copy(using: &transform) ?? path)
    }
}

/// Слово «pano» для строки: высота задаётся высотой СТРОЧНЫХ букв (`xHeight`), выносной элемент «p» уходит ниже строки, как
/// у настоящей буквы. Цвет — `.primary`.
public struct PanoWordmark: View {
    private let xHeight: CGFloat

    /// - Parameter xHeight: высота строчных букв в точках (13–16 — шапка окна, 11–12 — панель из строки меню).
    public init(xHeight: CGFloat = 14) {
        self.xHeight = xHeight
    }

    /// Насколько выносной элемент «p» уходит ниже строки при такой высоте строчных (у файла: 861 против 636).
    public static func descender(xHeight: CGFloat) -> CGFloat {
        (PanoLogoGeometry.canvas.height - PanoLogoGeometry.xHeight) * xHeight / PanoLogoGeometry.xHeight
    }

    public var body: some View {
        let scale = xHeight / PanoLogoGeometry.xHeight
        let size = CGSize(width: PanoLogoGeometry.canvas.width * scale, height: PanoLogoGeometry.canvas.height * scale)
        PanoLogo()
            .fill(.primary)
            .frame(width: size.width, height: size.height)
            // Строка — по высоте строчных: выносной элемент не раздвигает соседей.
            .frame(width: size.width, height: xHeight, alignment: .top)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("PANO")
    }
}

/// Разбор данных пути SVG: только команды, которые есть в файле логотипа (абсолютные M, C, H, V, L, Z). Чужая команда — ошибка
/// разработки (логотип неизменен), а не данных: разбор останавливается на ней, а тест проверяет, что слово собралось целиком.
enum SVGPathData {
    static func path(_ data: String) -> CGPath {
        let path = CGMutablePath()
        var numbers: [CGFloat] = []
        var command: Character?
        var current = CGPoint.zero
        var start = CGPoint.zero

        func flush() {
            guard let command else { return }
            switch command {
            case "M":
                guard numbers.count >= 2 else { return }
                current = CGPoint(x: numbers[0], y: numbers[1])
                start = current
                path.move(to: current)
                var index = 2
                while index + 1 < numbers.count {
                    current = CGPoint(x: numbers[index], y: numbers[index + 1])
                    path.addLine(to: current)
                    index += 2
                }
            case "L":
                var index = 0
                while index + 1 < numbers.count {
                    current = CGPoint(x: numbers[index], y: numbers[index + 1])
                    path.addLine(to: current)
                    index += 2
                }
            case "H":
                for x in numbers {
                    current = CGPoint(x: x, y: current.y)
                    path.addLine(to: current)
                }
            case "V":
                for y in numbers {
                    current = CGPoint(x: current.x, y: y)
                    path.addLine(to: current)
                }
            case "C":
                var index = 0
                while index + 5 < numbers.count {
                    let control1 = CGPoint(x: numbers[index], y: numbers[index + 1])
                    let control2 = CGPoint(x: numbers[index + 2], y: numbers[index + 3])
                    current = CGPoint(x: numbers[index + 4], y: numbers[index + 5])
                    path.addCurve(to: current, control1: control1, control2: control2)
                    index += 6
                }
            case "Z", "z":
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
            } else if character == " " || character == "," || character == "\n" {
                pushToken()
            } else if character == "-", !token.isEmpty {
                pushToken()
                token = "-"
            } else {
                token.append(character)
            }
        }
        pushToken()
        flush()
        return path
    }
}
