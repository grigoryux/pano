import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Отрисовка вида в PNG вне экрана (`ImageRenderer`) — для снимков в тестах и листов состояний.
/// Ни окна, ни курсора: картинка рождается в памяти. Живые анимации выключены (один спокойный кадр),
/// стекло рисуется имитацией.
///
/// ⚠️ `ImageRenderer` рисует всё, что стоит на AppKit (`ScrollView`, `TextField`, `ProgressView`, `Toggle`, `Picker`,
/// `Menu`, `.onDrop`, `.draggable`, `NSViewRepresentable`), «запрещающим знаком» на жёлтом фоне. Такие вещи в
/// `staticRender` не ставить: запасной вид — обычная раскладка, надпись, значок.
///
/// Перенесено из DeskOS (`LimitsDesign/Snapshot/SnapshotRenderer.swift`, коммит 0e5337c).
@MainActor
public enum SnapshotRenderer {
    public struct Output {
        public let png: Data
        public let image: CGImage
    }

    public static func render<V: View>(
        _ view: V,
        width: CGFloat,
        height: CGFloat? = nil,
        scale: CGFloat = 2,
        colorScheme: ColorScheme = .light
    ) -> Output? {
        let content = view
            .frame(width: width, height: height, alignment: .top)
            .fixedSize(horizontal: false, vertical: height == nil)
            .environment(\.colorScheme, colorScheme)
            .environment(\.locale, Locale(identifier: "ru_RU"))
            .environment(\.liveAnimations, false)
            .environment(\.staticRender, true)
        let renderer = ImageRenderer(content: content)
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(width: width, height: height)
        guard let image = renderer.cgImage, let png = pngData(image) else { return nil }
        return Output(png: png, image: image)
    }

    public static func pngData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}

/// Фон «окна» для снимков: мягкие цветные пятна, как обои macOS Tahoe, размытые стеклом окна.
public struct SnapshotBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    public init() {}

    private static let points: [SIMD2<Float>] = [
        [0, 0], [0.5, 0], [1, 0],
        [0, 0.5], [0.62, 0.42], [1, 0.5],
        [0, 1], [0.45, 1], [1, 1],
    ]
    private static let darkColors: [Color] = [
        Color(hex: 0x0E1B3D), Color(hex: 0x1A1446), Color(hex: 0x2B1036),
        Color(hex: 0x0B2B4A), Color(hex: 0x23205A), Color(hex: 0x3A1640),
        Color(hex: 0x061A2C), Color(hex: 0x10284A), Color(hex: 0x1D1238),
    ]
    private static let lightColors: [Color] = [
        Color(hex: 0xBFD8FF), Color(hex: 0xD9CCFF), Color(hex: 0xFFD3E2),
        Color(hex: 0xA9E3F2), Color(hex: 0xC9C2FF), Color(hex: 0xFFC9B8),
        Color(hex: 0x9FCBF5), Color(hex: 0xB9B2F2), Color(hex: 0xF7C0D6),
    ]

    public var body: some View {
        let dark = scheme == .dark
        let colors = dark ? Self.darkColors : Self.lightColors
        let tint: Color = dark ? Color.black.opacity(0.38) : Color.white.opacity(0.42)
        ZStack {
            MeshGradient(width: 3, height: 3, points: Self.points, colors: colors)
            // Стекло окна: размытие уже «в обоях», сверху — молочная или дымчатая тонировка.
            Rectangle().fill(tint)
        }
    }
}
