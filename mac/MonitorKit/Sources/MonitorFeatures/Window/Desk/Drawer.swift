import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Ящик справа: профили, журнал, настройки и права открываются поверх страницы, а не уводят с неё. Тень и затемнение под ним;
// нажатие мимо закрывает. Содержимое — те же панели, что и были, поэтому они не знают, что стоят в ящике.
// ═══════════════════════════════════════════════════════════════════════════════

struct DrawerLayer: View {
    let model: AppModel

    var body: some View {
        if model.selectedPane != .now {
            ZStack(alignment: .trailing) {
                Color.black.opacity(0.30)
                    .contentShape(Rectangle())
                    .onTapGesture { model.selectedPane = .now }
                    .accessibilityHidden(true)
                DrawerPanel(title: model.selectedPane.title, symbol: model.selectedPane.symbol, close: { model.selectedPane = .now }) {
                    PaneView(pane: model.selectedPane, model: model)
                        .environment(\.inDrawer, true)
                }
                .frame(width: 430)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            .transition(.opacity)
        }
    }
}

private struct DrawerPanel<Content: View>: View {
    let title: String
    let symbol: String
    let close: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Закрыть")
                .registerFrame("drawer.close")
            }
            .padding(.horizontal, 18)
            .frame(height: 54)
            Rectangle().fill(Palette.hairline).frame(height: 1)
            // Содержимое прижато к верху и обрезается снизу: на листе (без прокрутки) длинная панель иначе вылезла бы и вверх, на строку значков.
            content
                .frame(maxHeight: .infinity, alignment: .top)
                .clipped()
        }
        .frame(maxHeight: .infinity)
        .background(scheme == .dark ? Color(hex: 0x1B1C21) : Color(hex: 0xF4F4F7))
        .overlay(alignment: .leading) { Rectangle().fill(Palette.hairline).frame(width: 1).allowsHitTesting(false) }
        .shadow(color: .black.opacity(0.4), radius: 24, x: -6)
    }
}
