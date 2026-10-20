import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Малые знаки состояния: плашка, точка, значок в круге. Цвет только по смыслу (`Palette`).
// Перенесено из DeskOS (`LimitsDesign/Components/Labels.swift`, коммит 0e5337c): без масштаба виджетов.
// ═══════════════════════════════════════════════════════════════════════════════

/// Плашка состояния: «Всё на месте», «Нужен доступ», «Ждём экраны 3 из 4».
public struct StatusPill: View {
    private let text: String
    private let tone: Tone
    private let symbol: String?

    public init(_ text: String, tone: Tone, symbol: String? = nil) {
        self.text = text
        self.tone = tone
        self.symbol = symbol
    }

    public var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .bold))
            }
            Text(text)
                .font(Typo.caption.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(Palette.text(tone))
        }
        .foregroundStyle(tone)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(tone.opacity(0.14)))
    }
}

/// Кружок-точка цвета состояния.
public struct StateDot: View {
    private let tone: Tone
    private let size: CGFloat

    public init(_ tone: Tone, size: CGFloat = 8) {
        self.tone = tone
        self.size = size
    }

    public var body: some View {
        Circle()
            .fill(tone)
            .frame(width: size, height: size)
            .overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 0.5))
    }
}

/// Значок состояния в круге с мягкой заливкой цвета: «галочка» зелёная, «восклицательный знак» оранжевый.
public struct IconBadge: View {
    private let symbol: String
    private let tone: Tone
    private let size: CGFloat

    public init(symbol: String, tone: Tone, size: CGFloat = 44) {
        self.symbol = symbol
        self.tone = tone
        self.size = size
    }

    public var body: some View {
        ZStack {
            Circle().fill(tone.opacity(0.15))
            Circle().strokeBorder(tone.opacity(0.28), lineWidth: 1)
            Image(systemName: symbol)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(tone)
                .symbolRenderingMode(.monochrome)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
