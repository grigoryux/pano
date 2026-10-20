import SwiftUI

/// Фон «рабочего стола» под окном на листах состояний: ровный спокойный цвет (без градиентов — их нет нигде в программе).
/// Стекло окна на листе — `StaticWindowGlass` поверх этого фона.
public struct SnapshotBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    public init() {}

    public static func color(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x1A1E26) : Color(hex: 0xC5CDD8)
    }

    public var body: some View {
        Rectangle().fill(Self.color(scheme))
    }
}
