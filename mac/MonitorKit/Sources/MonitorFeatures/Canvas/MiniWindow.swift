import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Окно на макете: плашка с оттенком своей программы (`WindowTones`), строка заголовка со светофором, тонкий край, крупный настоящий
// значок в видимой части окна. Что внутри окна, программа не знает и не выдумывает. Не на своём месте — оранжевое кольцо.
// ═══════════════════════════════════════════════════════════════════════════════

struct MiniWindow: View {
    let window: StageWindow
    let icons: any AppIconProviding
    /// Рамки окна и значка для тестов; `nil` — не записывать.
    var frameID: String?
    var iconFrameID: String?

    var body: some View {
        let rect = window.rect
        let short = min(rect.width, rect.height)
        let radius = window.isFullScreen ? 0 : min(max(short * 0.055, 1.5), 7)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let title = window.isFullScreen ? 0 : min(max(rect.height * 0.08, 2), 13)
        let tint = window.bundleID.flatMap { icons.tint(forBundleID: $0) }
        ZStack(alignment: .topLeading) {
            shape.fill(WindowTones.body(tint))
                .shadow(color: WindowTones.shadow, radius: min(short * 0.03, 3), y: min(short * 0.014, 1.5))
            if title > 0 {
                Rectangle()
                    .fill(WindowTones.title(tint))
                    .frame(height: title)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .continuous))
                // Светофор рисуется, только если три точки читаются: на крошечном окне они слиплись бы в черту.
                if title >= 5.5, rect.width >= title * 5 {
                    TrafficLights(size: (title * 0.42).rounded(.up), isOn: window.isFront)
                        .padding(.leading, title * 0.55)
                        .frame(height: title)
                }
            }
            if window.isMisplaced {
                shape.strokeBorder(Palette.orange, lineWidth: short > 40 ? 2 : 1.5)
            } else {
                shape.strokeBorder(WindowTones.edge, lineWidth: short > 24 ? 1 : 0.5)
            }
            if let icon = window.icon {
                AppIconView(bundleID: window.bundleID, size: icon.size, icons: icons)
                    .modifier(OptionalFrame(id: iconFrameID))
                    .position(x: icon.center.x - rect.minX, y: icon.center.y - rect.minY)
            }
        }
        .frame(width: rect.width, height: rect.height, alignment: .topLeading)
        // Рамка — до `.position` (позиционирующая обёртка занимает всё предложенное место).
        .modifier(OptionalFrame(id: frameID))
        .position(x: rect.midX, y: rect.midY)
        .accessibilityHidden(true)
    }
}

private struct TrafficLights: View {
    let size: CGFloat
    let isOn: Bool

    var body: some View {
        HStack(spacing: max(1, size * 0.55)) {
            ForEach(WindowTones.lights, id: \.self) { hex in
                Circle()
                    .fill(isOn ? AnyShapeStyle(Color(hex: hex)) : AnyShapeStyle(WindowTones.lightOff))
                    .frame(width: size, height: size)
            }
        }
    }
}

/// Значок приложения: настоящий из системы, а если приложения нет (или идентификатора нет) — спокойный запасной знак окна.
struct AppIconView: View {
    let bundleID: String?
    let size: CGFloat
    let icons: any AppIconProviding

    var body: some View {
        if let bundleID, let image = icons.icon(forBundleID: bundleID) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            Image(systemName: PanoIcon.window)
                .font(.system(size: size * 0.72, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }
}
