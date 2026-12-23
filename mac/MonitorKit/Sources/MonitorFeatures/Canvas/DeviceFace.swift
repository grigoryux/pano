import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Монитор на макете — как настоящий: тонкая чёрная рамка, экран с обоями владельца, ровная полоска строки меню, у ноутбука — вырез
// камеры и основание. Рисуется двумя слоями: задний (корпус с рамкой и обои) под окнами, передний (затемнение и вырез) поверх них. Углы окон
// не вылезают за скругление экрана сами (`DeviceGeometry.corners`), поэтому рамка лежит под окнами: окно, которое едет с монитора на
// монитор, проплывает над корпусами, а не ныряет под них. Монитора нет или он выключен — тот же корпус погасшим; ждём его или он подключён
// не так — в оранжевой обводке. Никаких переходов цвета: корпус, поля и блики — ровные.
// ═══════════════════════════════════════════════════════════════════════════════

enum DeviceTones {
    /// Рамка настоящего монитора чёрная в любой теме.
    static let bezel = Color(hex: 0x0A0A0C)
    /// Тонкий край корпуса: в тёмной теме без него чёрная рамка сливалась бы с тёмным окном.
    static let edge = Tone(light: Color.black.opacity(0.55), dark: Color.white.opacity(0.20))
    /// Экран без обоев (их нельзя прочитать или они ещё читаются).
    static let screen = Tone(0x8FA5C4, dark: 0x25304A)
    /// Строка меню — поверх среднего цвета верха обоев (нет обоев — поверх ровного экрана).
    static let menuBar = Color.white.opacity(0.18)
    /// Основание ноутбука: алюминий и выемка для пальца.
    static let base = Tone(0xBFC3CA, dark: 0x8B8F97)
    static let groove = Tone(0x989DA6, dark: 0x63676F)
    static let hinge = Tone(0x2C2D31, dark: 0x4A4C52)
    /// Погасший корпус: монитора сейчас нет.
    static let offBody = Tone(light: Color.black.opacity(0.13), dark: Color.white.opacity(0.10))
    static let offScreen = Tone(light: Color.black.opacity(0.05), dark: Color.black.opacity(0.22))
}

extension DeviceGeometry {
    /// Корпус и экран — в точках самого корпуса (начало — его левый верхний угол).
    var bodyShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: bodyRadius, bottomLeadingRadius: bodyBottomRadius, bottomTrailingRadius: bodyBottomRadius,
            topTrailingRadius: bodyRadius, style: .continuous)
    }

    var screenShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: screenRadius, bottomLeadingRadius: screenBottomRadius, bottomTrailingRadius: screenBottomRadius,
            topTrailingRadius: screenRadius, style: .continuous)
    }

    /// Место экрана внутри корпуса.
    var screenInBody: CGRect { screen.offsetBy(dx: -body.minX, dy: -body.minY) }
}

// MARK: - Обои

/// Обои на экране: как их кладёт macOS («Заполнить», «Вписать», «Растянуть»), без обоев — ровный цвет.
///
/// ⚠️ Мышь обои не берут: «Заполнить» больше экрана, а `clipShape` режет рисунок, но не область нажатий — невидимый край квадратных обоев
/// macOS (6016×6016) ложился на карточки профилей и крупную строку панели, и «···» с «Отменить» не нажимались (`HitAreaTests`).
struct WallpaperView: View {
    let wallpaper: Wallpaper?
    let size: CGSize

    var body: some View {
        Group {
            if let wallpaper {
                let image = Image(decorative: wallpaper.image(forWidth: size.width), scale: 1).resizable().interpolation(.high)
                Group {
                    switch wallpaper.placement {
                    case .fill: image.aspectRatio(contentMode: .fill)
                    case .fit: image.aspectRatio(contentMode: .fit)
                    case .stretch: image
                    }
                }
                .frame(width: size.width, height: size.height)
                .background(Color(hex: wallpaper.backing))
            } else {
                Rectangle().fill(DeviceTones.screen).frame(width: size.width, height: size.height)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Подключённый монитор

/// Задний слой: основание, корпус, обои. Окна лягут поверх.
struct DeviceBack: View {
    /// Что под окнами.
    enum Desk: Equatable {
        case wallpaper(menuBar: Bool)
        /// Стол «во весь экран»: ни обоев, ни строки меню, поля у окна и полоса у выреза — чёрные.
        case black
    }

    let device: StageLayout.Device
    let wallpaper: Wallpaper?
    var desk = Desk.wallpaper(menuBar: true)
    /// Рамка корпуса для тестов; `nil` — не записывать.
    var frameID: String?

    /// Высота строки меню macOS 26 в точках экрана: у ноутбука с вырезом — по вырезу (замер 24.12.2026: окна начинаются с 39 и с 30).
    private var menuBar: CGFloat {
        let points: CGFloat = device.geometry.notch == nil ? 30 : 39
        return max(device.geometry.screen.height * points / max(device.monitor.bounds.height, 1), 1)
    }

    var body: some View {
        let geometry = device.geometry
        let screen = geometry.screenInBody
        if let base = geometry.base {
            LaptopBase(size: base.size, off: false)
                .position(x: base.midX, y: base.midY)
        }
        ZStack(alignment: .topLeading) {
            geometry.bodyShape.fill(DeviceTones.bezel)
            ZStack(alignment: .top) {
                switch desk {
                case .black:
                    Rectangle().fill(Color.black)
                case .wallpaper(let hasMenuBar):
                    WallpaperView(wallpaper: wallpaper, size: screen.size)
                    if hasMenuBar {
                        ZStack {
                            if let bar = wallpaper?.bar { Rectangle().fill(Color(hex: bar)) }
                            Rectangle().fill(DeviceTones.menuBar)
                        }
                        .frame(height: menuBar)
                    }
                }
            }
            .frame(width: screen.width, height: screen.height)
            .clipShape(geometry.screenShape)
            .offset(x: screen.minX, y: screen.minY)
            geometry.bodyShape.strokeBorder(DeviceTones.edge, lineWidth: geometry.bezel > 2 ? 1 : 0.5)
        }
        .frame(width: geometry.body.width, height: geometry.body.height, alignment: .topLeading)
        .modifier(OptionalFrame(id: frameID))
        .position(x: geometry.body.midX, y: geometry.body.midY)
        .accessibilityHidden(true)
    }
}

/// Передний слой: затемнение (экран такой же тёмный, как настоящий при выбранной яркости) и вырез.
struct DeviceFront: View {
    let device: StageLayout.Device
    /// Затемнение, проценты.
    var dimming = 0

    var body: some View {
        let geometry = device.geometry
        let screen = geometry.screenInBody
        ZStack(alignment: .topLeading) {
            if dimming > 0 {
                geometry.screenShape
                    .fill(Color.black.opacity(Double(min(dimming, 100)) / 100))
                    .frame(width: screen.width, height: screen.height)
                    .offset(x: screen.minX, y: screen.minY)
            }
            if let notch = geometry.notch {
                UnevenRoundedRectangle(
                    bottomLeadingRadius: notch.height * 0.45, bottomTrailingRadius: notch.height * 0.45, style: .continuous)
                    .fill(DeviceTones.bezel)
                    .frame(width: notch.width, height: notch.height)
                    .offset(x: notch.minX - geometry.body.minX, y: notch.minY - geometry.body.minY - 0.5)
            }
        }
        .frame(width: geometry.body.width, height: geometry.body.height, alignment: .topLeading)
        .position(x: geometry.body.midX, y: geometry.body.midY)
        .accessibilityHidden(true)
    }
}

/// Рамка погасшего монитора: корпус без экрана (сквозь экран видно окно программы).
private struct BezelRing: Shape {
    let geometry: DeviceGeometry

    func path(in rect: CGRect) -> Path {
        var path = geometry.bodyShape.path(in: rect)
        path.addPath(geometry.screenShape.path(in: geometry.screenInBody))
        return path
    }
}

/// Основание ноутбука: полоска алюминия шире крышки, с выемкой посередине.
private struct LaptopBase: View {
    let size: CGSize
    let off: Bool

    var body: some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: size.height * 0.12, bottomLeadingRadius: size.height * 0.85, bottomTrailingRadius: size.height * 0.85,
            topTrailingRadius: size.height * 0.12, style: .continuous)
        ZStack(alignment: .top) {
            shape.fill(off ? AnyShapeStyle(DeviceTones.offBody) : AnyShapeStyle(DeviceTones.base))
            if !off, size.height >= 3 {
                UnevenRoundedRectangle(
                    bottomLeadingRadius: size.height * 0.35, bottomTrailingRadius: size.height * 0.35, style: .continuous)
                    .fill(DeviceTones.groove)
                    .frame(width: size.width * 0.13, height: size.height * 0.38)
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }
}

/// Петля между створками тройного монитора.
struct HingeView: View {
    let rect: CGRect

    var body: some View {
        RoundedRectangle(cornerRadius: min(rect.width, rect.height) * 0.3, style: .continuous)
            .fill(DeviceTones.hinge)
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
            .accessibilityHidden(true)
    }
}

// MARK: - Монитора нет

/// Погасший корпус: монитор не подключён, выключен или это второй вход, на котором картинки не видно. `outline` — оранжевая обводка:
/// ждём его, он не узнан, решения о втором входе ещё нет.
struct AwayDevice<Content: View>: View {
    let device: StageLayout.Device
    let outline: Bool
    var frameID: String?
    @ViewBuilder var content: Content

    var body: some View {
        let geometry = device.geometry
        let screen = geometry.screenInBody
        if let base = geometry.base {
            LaptopBase(size: base.size, off: true)
                .position(x: base.midX, y: base.midY)
        }
        ZStack(alignment: .topLeading) {
            BezelRing(geometry: geometry).fill(DeviceTones.offBody, style: FillStyle(eoFill: true))
            geometry.screenShape
                .fill(DeviceTones.offScreen)
                .frame(width: screen.width, height: screen.height)
                .offset(x: screen.minX, y: screen.minY)
            content
                .frame(width: geometry.body.width, height: geometry.body.height)
            if outline {
                geometry.bodyShape.strokeBorder(Palette.orange, lineWidth: geometry.bezel > 2 ? 2 : 1.5)
            }
        }
        .frame(width: geometry.body.width, height: geometry.body.height, alignment: .topLeading)
        .modifier(OptionalFrame(id: frameID))
        .position(x: geometry.body.midX, y: geometry.body.midY)
        .accessibilityHidden(true)
    }
}
