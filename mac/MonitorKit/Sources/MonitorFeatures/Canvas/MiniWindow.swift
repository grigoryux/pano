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
        let corners = window.corners.atLeast(window.isFullScreen ? 0 : min(max(short * 0.055, 1.5), 7))
        let shape = Self.shape(corners)
        let tint = window.bundleID.flatMap { icons.tint(forBundleID: $0) }
        // Кольцо «не на месте» ложится по краю окна, а строка заголовка начинается под ним: светофор и цвет программы остаются видны.
        let ring: CGFloat = window.isMisplaced ? (short > 40 ? 2 : 1.5) : 0
        ZStack(alignment: .topLeading) {
            shape.fill(WindowTones.body(tint))
                .shadow(color: WindowTones.shadow, radius: min(short * 0.03, 3), y: min(short * 0.014, 1.5))
            if !window.isFullScreen {
                titleBar(tint, left: max(corners.topLeading - ring, 0), right: max(corners.topTrailing - ring, 0))
                    .padding(ring)
            }
            // Край, кольцо и значок есть у окна всегда, а видны, когда надо: появись они посреди пути, они встали бы сразу по новому размеру
            // и месту, пока само окно ещё едет.
            shape.strokeBorder(WindowTones.edge, lineWidth: short > 24 ? 1 : 0.5)
                .opacity(window.isMisplaced ? 0 : 1)
            shape.strokeBorder(Palette.orange, lineWidth: short > 40 ? 2 : 1.5)
                .opacity(window.isMisplaced ? 1 : 0)
            icon
        }
        .frame(width: rect.width, height: rect.height, alignment: .topLeading)
        // Рамка — до `.position` (позиционирующая обёртка занимает всё предложенное место).
        .modifier(OptionalFrame(id: frameID))
        // Окно едет одним предметом, а не кусками.
        .geometryGroup()
        .position(x: rect.midX, y: rect.midY)
        .motion(Motion.glide(after: window.moveOrder), value: window.place)
        .motion(Motion.appear, value: window.isMisplaced)
        .accessibilityHidden(true)
    }

    /// Значок в видимой части окна; окно закрыто другими или слишком мало — значок прозрачный, посередине.
    private var icon: some View {
        let rect = window.rect
        let spot = window.icon ?? IconPlacement.Spot(
            center: CGPoint(x: rect.midX, y: rect.midY), size: max(1, min(rect.width, rect.height) * 0.3))
        return AppIconView(bundleID: window.bundleID, size: spot.size, icons: icons)
            .modifier(OptionalFrame(id: window.icon == nil ? nil : iconFrameID))
            .position(x: spot.center.x - rect.minX, y: spot.center.y - rect.minY)
            .opacity(window.icon == nil ? 0 : 1)
    }

    private static func shape(_ corners: CornerRadii) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: corners.topLeading, bottomLeadingRadius: corners.bottomLeading, bottomTrailingRadius: corners.bottomTrailing,
            topTrailingRadius: corners.topTrailing, style: .continuous)
    }

    private func titleBar(_ tint: IconTint?, left: CGFloat, right: CGFloat) -> some View {
        let height = min(max(window.rect.height * 0.08, 2), 13)
        return ZStack(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: left, topTrailingRadius: right, style: .continuous)
                .fill(WindowTones.title(tint))
            // Светофор рисуется, только если три точки читаются: на крошечном окне они слиплись бы в черту.
            if height >= 5.5, window.rect.width >= height * 5 {
                TrafficLights(size: (height * 0.42).rounded(.up), isOn: window.isFront)
                    .padding(.leading, height * 0.55)
            }
        }
        .frame(height: height)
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
