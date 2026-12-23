import AppKit
import MonitorDesign
import MonitorFeatures
import SwiftUI

/// Один лист: имя файла, ширина, вид и масштаб (точек на пиксель).
struct Sheet {
    let name: String
    let width: CGFloat
    let scale: CGFloat
    let view: AnyView

    init(name: String, width: CGFloat, scale: CGFloat = 2, view: AnyView) {
        self.name = name
        self.width = width
        self.scale = scale
        self.view = view
    }
}

/// Настоящие значки программ и рисованная панорама вместо обоев владельца — одинаково у всех листов с макетом.
@MainActor
func dressed(_ model: AppModel) -> AppModel {
    model.icons = SystemAppIcons()
    model.wallpapers = DemoWallpapers()
    model.wallpapers.refresh(for: model.canvas)
    return model
}

/// Лист: заголовок, пояснение и содержимое на «обоях» (в светлой и тёмной теме).
struct SheetFrame<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 22, weight: .bold))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            content
        }
        .padding(32)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(SnapshotBackdrop())
        .environment(\.timeZone, MonitorFixtures.timeZone)
    }
}

/// Подпись над ячейкой листа.
struct CellLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
    }
}

/// Окно программы для показа. Шапку (строку светофора со словом «pano» и значками), стекло окна и правую панель рисует сама
/// `MainWindow` (на листе — их рисованные копии); макет добавляет только то, что в программе рисует система: светофор, скругление
/// окна с полосой инструментов (26 pt в macOS 26), тонкий край и тень.
struct WindowMock<Content: View>: View {
    let title: String
    let width: CGFloat
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        content
            .frame(width: width)
            .overlay(alignment: .topLeading) { TrafficLightsMock() }
            .accessibilityLabel(title)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10), lineWidth: 1))
            .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.22), radius: 28, y: 12)
    }
}

/// Светофор окна с полосой инструментов macOS 26 (замер 24.12.2026): 14 точек, шаг 23, от края и от верха по 19.
struct TrafficLightsMock: View {
    var body: some View {
        HStack(spacing: 9) {
            ForEach([0xFF5F57, 0xFEBC2E, 0x28C840] as [UInt32], id: \.self) { color in
                Circle().fill(Color(hex: color)).frame(width: 14, height: 14)
            }
        }
        .padding([.leading, .top], 19)
    }
}

/// Панель окна без рамки и боковой панели — для листов, где важна только сама панель.
struct PanelMock<Content: View>: View {
    let width: CGFloat
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        content
            .frame(width: width)
            .background(scheme == .dark ? Color(hex: 0x1E2026).opacity(0.80) : Color.white.opacity(0.58))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(scheme == .dark ? 0.14 : 0.55), lineWidth: 1))
            // Тень — у панели целиком: без слоя-группы `.shadow` ложится на каждый слой внутри (красная «Удалить», пустая карточка).
            .compositingGroup()
            .shadow(color: .black.opacity(scheme == .dark ? 0.4 : 0.16), radius: 18, y: 8)
    }
}

/// Список кусками по `size` (ряды листа).
func chunked<T>(_ array: [T], by size: Int) -> [[T]] {
    stride(from: 0, to: array.count, by: size).map { Array(array[$0..<min($0 + size, array.count)]) }
}
