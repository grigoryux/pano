import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Полоса системного вопроса над блоком «Профили» (владелец 09.11.2026): только когда что-то нужно от человека или от мониторов, одна за
// раз (`SystemBanner`, тот же порядок, что у строки состояния) — настройка DisplayLink, «TriFold-M не узнан», «подключён дважды», «Нужен
// доступ к окнам», ожидание мониторов, сбои. Скруглённая полоса во всю ширину: значок, заголовок, пояснение, одна главная кнопка и тихая
// ссылка. Подложка по смыслу: внимание — оранжевая, сбой — красная, ожидание — нейтральная. Нет вопроса — полосы нет вовсе.
// ═══════════════════════════════════════════════════════════════════════════════

struct SystemBannerView: View {
    let model: AppModel
    let banner: SystemBanner
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: banner.symbol)
                .font(.system(size: 20, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(banner.tone.palette)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title)
                    .font(.system(size: 14, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle = banner.subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .registerFrame("banner.text")
            if banner.primary != nil || banner.secondary != nil {
                HStack(alignment: .center, spacing: 10) {
                    if let primary = banner.primary {
                        Button(model.callToActionTitle(primary)) { model.perform(primary.command) }
                            .buttonStyle(.borderedProminent)
                            .disabled(model.activity != nil || !model.availability.isEnabled(primary.command))
                            .registerFrame("banner.primary")
                    }
                    if let secondary = banner.secondary {
                        Button { model.perform(secondary.command) } label: {
                            Text(model.callToActionTitle(secondary))
                                .font(.system(size: 13, weight: .medium))
                        }
                        .buttonStyle(QuietLinkButtonStyle())
                        .disabled(model.activity != nil || !model.availability.isEnabled(secondary.command))
                        .registerFrame("banner.secondary")
                    }
                }
                .fixedSize()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(shape.fill(fill))
        .overlay(shape.strokeBorder(stroke, lineWidth: 1).allowsHitTesting(false))
        .accessibilityElement(children: .contain)
        .registerFrame("banner")
    }

    /// Подложка по смыслу: ровный мягкий цвет (без градиента), в тёмной теме — чуть плотнее.
    private var fill: AnyShapeStyle {
        let dark = scheme == .dark
        switch banner.tone {
        case .attention: return AnyShapeStyle(Palette.orange.opacity(dark ? 0.16 : 0.10))
        case .bad: return AnyShapeStyle(Palette.red.opacity(dark ? 0.16 : 0.09))
        case .progress: return AnyShapeStyle(Palette.blue.opacity(dark ? 0.16 : 0.08))
        case .neutral, .good: return AnyShapeStyle(Color.primary.opacity(dark ? 0.07 : 0.05))
        }
    }

    private var stroke: AnyShapeStyle {
        switch banner.tone {
        case .attention: AnyShapeStyle(Palette.orange.opacity(0.35))
        case .bad: AnyShapeStyle(Palette.red.opacity(0.35))
        case .progress: AnyShapeStyle(Palette.blue.opacity(0.30))
        case .neutral, .good: AnyShapeStyle(Palette.hairline)
        }
    }
}
