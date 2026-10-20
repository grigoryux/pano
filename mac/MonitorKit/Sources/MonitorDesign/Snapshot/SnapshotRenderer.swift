import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Отрисовка вида в PNG вне экрана (`ImageRenderer`) — для снимков в тестах и листов состояний.
/// Ни окна, ни курсора: картинка рождается в памяти. Живые анимации выключены (один спокойный кадр),
/// стекло рисуется имитацией (`StaticWindowGlass`, `FloatingGlass`): настоящее `ImageRenderer` не видит.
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
