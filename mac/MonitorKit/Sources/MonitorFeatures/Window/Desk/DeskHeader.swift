import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Верх окна — как у DeskOS: слева имя, справа капсула значков (обновить, профили, журнал, настройки) и знак доступа. Всё, что нужно
// редко, лежит за этими значками и открывается справа; главная страница одна. Полосу окна заменяет эта строка (светофор системы
// стоит слева, поэтому первые 74 pt пусты); окно за неё можно двигать.
// ═══════════════════════════════════════════════════════════════════════════════

/// Имя программы: три панели-штриха (как на значке) и слово.
struct Wordmark: View {
    var body: some View {
        HStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: 2) {
                bar(height: 11, tone: Palette.blue)
                bar(height: 11, tone: Color(hex: 0x9A7BFF))
                bar(height: 14, tone: Palette.orange)
            }
            Text("PANO")
                .font(.system(size: 14, weight: .heavy))
                .kerning(2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("PANO")
    }

    private func bar(height: CGFloat, tone: some ShapeStyle) -> some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(tone)
            .frame(width: 6, height: height)
    }
}

struct DeskHeader: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            Color.clear.frame(width: 62, height: 1)
            Wordmark()
            Spacer(minLength: 12)
            AccessMark(model: model)
            IconPill([
                IconPillItem(id: "refresh", symbol: "arrow.clockwise", label: "Обновить") { model.refresh() },
                pane(.profiles, "Профили"),
                pane(.journal, "Журнал"),
                pane(.settings, "Настройки"),
            ])
        }
        .padding(.leading, 12)
        .padding(.trailing, 16)
        .frame(height: 54)
    }

    private func pane(_ pane: Pane, _ label: String) -> IconPillItem {
        IconPillItem(id: pane.rawValue, symbol: pane.symbol, label: label, isSelected: model.selectedPane == pane) {
            model.selectedPane = model.selectedPane == pane ? .now : pane
        }
    }
}

/// Знак права «Универсальный доступ»: зелёный щит, когда всё хорошо; оранжевая плашка с подписью, когда окна без него не вернуть.
struct AccessMark: View {
    let model: AppModel

    var body: some View {
        Button {
            model.selectedPane = model.selectedPane == .permissions ? .now : .permissions
        } label: {
            if model.permissionNeedsAttention {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Нужен доступ к окнам")
                        .font(Typo.row.weight(.semibold))
                }
                .foregroundStyle(Palette.orange)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(Capsule().fill(Palette.orange.opacity(0.14)))
                .overlay(Capsule().strokeBorder(Palette.orange.opacity(0.3), lineWidth: 1))
            } else {
                Image(systemName: model.permission == .granted ? "checkmark.shield.fill" : "shield")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(model.permission == .granted ? AnyShapeStyle(Palette.green) : AnyShapeStyle(.secondary))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(model.permission == .granted ? AnyShapeStyle(Palette.green.opacity(0.14)) : AnyShapeStyle(Color.primary.opacity(0.06))))
                    .overlay(Circle().strokeBorder(model.permission == .granted ? AnyShapeStyle(Palette.green.opacity(0.28)) : AnyShapeStyle(Palette.hairline), lineWidth: 1))
            }
        }
        .buttonStyle(.plain)
        .help(model.permissionNeedsAttention ? "Выдать доступ к окнам" : "Права")
        .accessibilityLabel(model.permissionNeedsAttention ? "Нужен доступ к окнам: открыть «Права»" : "Права")
        .registerFrame("header.access")
    }
}
