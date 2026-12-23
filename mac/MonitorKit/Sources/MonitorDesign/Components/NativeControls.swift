import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Системные элементы macOS 26 — переключатель, ползунок, список, стеклянная кнопка. В программе это настоящие системные элементы:
// macOS сама рисует их в новом виде, анимирует и озвучивает. На листе состояний (`staticRender`) вместо них — рисованные двойники:
// `ImageRenderer` рисует системные «запрещающим знаком» (замер 20.10: переключатель и ползунок дают жёлтый знак,
// а обычные кнопки `.bordered` и `.borderedProminent` рисуются как есть — им двойники не нужны).
//
// ⚠️ В невидимом окне тестов системный переключатель и ползунок НЕЛЬЗЯ нажимать синтетическим событием мыши: на нажатии у
// AppKit свой цикл слежения, он ждёт отпускания из очереди и вешает процесс тестов (замер 20.10). Тесты проверяют их
// иначе: элемент под точкой (`hitTest`) и действие самого элемента (`performClick`, значение + `sendAction`).
//
// Стекло (`.glassEffect`, кнопки `.glass`) на листе пропадает целиком, вместе с надписью, а на снимке настоящего окна — без надписи, но
// и без капсулы (стекло накладывает оконный сервер, когда окно уже на экране). Поэтому у стеклянной кнопки двойник не только на листе, но
// и на таком снимке (`drawnGlass`): без него кнопка на картинке — голое слово. Плавающие плашки — `FloatingGlass`, по тому же правилу.
//
// Окно тестов никогда не бывает действующим, и системные переключатель и ползунок на его снимке серые, хотя включены. На картинках для
// страницы проекта (`drawnControls`) вместо них те же двойники; их размеры — замер системных у каждого `controlSize` (24.12.2026).
// ═══════════════════════════════════════════════════════════════════════════════

/// Стеклянная кнопка macOS 26 («Запомнить», «Вернуть», главная кнопка вопроса); заметная — стекло цвета акцента. Размер — `.controlSize`.
public struct PanoGlassButtonStyle: PrimitiveButtonStyle {
    private let prominent: Bool

    public init(prominent: Bool = false) {
        self.prominent = prominent
    }

    public func makeBody(configuration: Configuration) -> some View {
        PanoGlassButtonBody(configuration: configuration, prominent: prominent)
    }
}

public extension PrimitiveButtonStyle where Self == PanoGlassButtonStyle {
    /// `.buttonStyle(.panoGlass(prominent: true))` — единственный путь к стеклянной кнопке в экранах программы (`lint.sh`).
    static func panoGlass(prominent: Bool = false) -> Self { PanoGlassButtonStyle(prominent: prominent) }
}

private struct PanoGlassButtonBody: View {
    let configuration: PrimitiveButtonStyleConfiguration
    let prominent: Bool
    @Environment(\.staticRender) private var staticRender
    @Environment(\.drawnGlass) private var drawnGlass

    var body: some View {
        if staticRender || drawnGlass {
            Button(configuration).buttonStyle(DrawnGlassButtonStyle(prominent: prominent))
        } else if prominent {
            Button(configuration).buttonStyle(.glassProminent)
        } else {
            Button(configuration).buttonStyle(.glass)
        }
    }
}

/// Двойник стеклянной кнопки: капсула тех же размеров (замер 24.12.2026: высота 21, 26, 30, 38 у четырёх размеров).
private struct DrawnGlassButtonStyle: ButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        DrawnGlassButtonBody(configuration: configuration, prominent: prominent)
    }
}

private struct DrawnGlassButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let (height, margin, font): (CGFloat, CGFloat, CGFloat) = switch controlSize {
        case .mini, .small: (21, 9, 11)
        case .large: (30, 14, 13)
        case .extraLarge: (38, 17, 13)
        default: (26, 12, 13)
        }
        configuration.label
            .font(.system(size: font, weight: .medium))
            .foregroundStyle(prominent ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
            .opacity(isEnabled ? 1 : 0.4)
            .padding(.horizontal, margin)
            .frame(height: height)
            .background {
                if prominent {
                    Capsule().fill(Color.accentColor).opacity(isEnabled ? 1 : 0.45)
                } else {
                    Capsule().fill(dark ? Color.white.opacity(0.11) : Color.white.opacity(0.85))
                    // Дуги — круговые: у капсулы с непрерывными углами снимок слоёв рисует обводку с хвостами у краёв.
                    Capsule(style: .circular).strokeBorder(dark ? Color.white.opacity(0.13) : Color.black.opacity(0.09), lineWidth: 1)
                }
            }
            .contentShape(Capsule())
    }
}

/// Переключатель: системный `.switch` в программе, рисованный двойник на листе.
public struct PanoSwitchStyle: ToggleStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        PanoSwitchBody(configuration: configuration)
    }
}

private struct PanoSwitchBody: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.staticRender) private var staticRender
    @Environment(\.drawnControls) private var drawnControls
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.labelsVisibility) private var labelsVisibility

    var body: some View {
        if staticRender || drawnControls {
            HStack(spacing: 10) {
                // Подпись скрыта (`.labelsHidden()`) — как у системного: только сам переключатель.
                if labelsVisibility != .hidden {
                    configuration.label
                }
                track
            }
            .opacity(isEnabled ? 1 : 0.45)
        } else {
            Toggle(configuration)
                .toggleStyle(.switch)
        }
    }

    /// Двойник системного переключателя macOS 26: капсула цвета акцента и широкий белый ползунок.
    private var track: some View {
        let (size, knob, inset): (CGSize, CGSize, CGFloat) = switch controlSize {
        case .mini: (CGSize(width: 36, height: 16), CGSize(width: 21, height: 13), 1.5)
        case .small: (CGSize(width: 44, height: 20), CGSize(width: 26, height: 16), 2)
        case .large: (CGSize(width: 64, height: 28), CGSize(width: 38, height: 24), 2)
        case .extraLarge: (CGSize(width: 80, height: 36), CGSize(width: 47, height: 30), 3)
        default: (CGSize(width: 54, height: 24), CGSize(width: 32, height: 20), 2)
        }
        return Capsule()
            .fill(configuration.isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Palette.track))
            .frame(width: size.width, height: size.height)
            .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.22), radius: 1, y: 0.5)
                    .frame(width: knob.width, height: knob.height)
                    .padding(.horizontal, inset)
            }
    }
}

/// Ползунок: системный `Slider` в программе (с солнцами по краям, если это яркость), рисованный двойник на листе.
/// Значение округляется до шага в самой привязке, а не через `step` ползунка: с шагом macOS рисует засечки под дорожкой.
public struct PanoSlider: View {
    @Binding private var value: Double
    private let range: ClosedRange<Double>
    private let step: Double
    private let showsSuns: Bool
    private let accessibilityLabel: String
    private let valueText: (Double) -> String
    private let onEditingChanged: (Bool) -> Void
    /// Цвет заполненной части; `nil` — цвет акцента, как у системного.
    private let tint: Color?
    @Environment(\.staticRender) private var staticRender
    @Environment(\.drawnControls) private var drawnControls
    @Environment(\.isEnabled) private var isEnabled

    public init(
        value: Binding<Double>,
        in range: ClosedRange<Double>,
        step: Double,
        showsSuns: Bool = false,
        tint: Color? = nil,
        accessibilityLabel: String,
        valueText: @escaping (Double) -> String = { "\(Int($0.rounded()))" },
        onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) {
        self._value = value
        self.range = range
        self.step = step
        self.showsSuns = showsSuns
        self.tint = tint
        self.accessibilityLabel = accessibilityLabel
        self.valueText = valueText
        self.onEditingChanged = onEditingChanged
    }

    public var body: some View {
        HStack(spacing: 8) {
            if showsSuns {
                Image(systemName: PanoIcon.brightnessLow)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            if staticRender || drawnControls {
                DrawnSlider(fraction: fraction(value), isEnabled: isEnabled, tint: tint ?? Color.accentColor)
            } else {
                Slider(value: quantized, in: range, onEditingChanged: onEditingChanged) {
                    Text(accessibilityLabel)
                }
                .labelsHidden()
                .tint(tint)
                .accessibilityValue(valueText(value))
            }
            if showsSuns {
                Image(systemName: PanoIcon.brightnessHigh)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
    }

    /// Значение кратно шагу и в пределах.
    private var quantized: Binding<Double> {
        Binding(
            get: { value },
            set: { raw in
                let snapped = Quantize.toStep(raw, step)
                let next = min(max(snapped, range.lowerBound), range.upperBound)
                if next != value { value = next }
            }
        )
    }

    private func fraction(_ number: Double) -> Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return min(max((number - range.lowerBound) / span, 0), 1)
    }
}

/// Двойник системного ползунка macOS 26: тонкая дорожка, залитая цветом акцента до ползунка, белый ползунок.
private struct DrawnSlider: View {
    let fraction: Double
    let isEnabled: Bool
    let tint: Color
    @Environment(\.controlSize) private var controlSize

    var body: some View {
        let (knob, line): (CGSize, CGFloat) = switch controlSize {
        case .mini: (CGSize(width: 16, height: 12), 4)
        case .small: (CGSize(width: 18, height: 14), 4)
        case .large, .extraLarge: (CGSize(width: 24, height: 20), 6)
        default: (CGSize(width: 20, height: 16), 6)
        }
        GeometryReader { proxy in
            let travel = max(1, proxy.size.width - knob.width)
            let x = knob.width / 2 + travel * fraction
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track).frame(height: line)
                Capsule().fill(tint).frame(width: max(line, x), height: line).opacity(isEnabled ? 1 : 0.4)
                Capsule()
                    .fill(Color.white)
                    .frame(width: knob.width, height: knob.height)
                    .shadow(color: .black.opacity(0.22), radius: 1.5, y: 0.5)
                    .overlay(Capsule().strokeBorder(Color.black.opacity(0.06), lineWidth: 0.5))
                    .position(x: x, y: proxy.size.height / 2)
            }
        }
        .frame(height: knob.height)
    }
}

/// Кнопка-значок без рамки (углы панелей, крестики): мягкая подложка при наведении и нажатии. Своя, а не `.borderless`:
/// системная на листе рисуется «запрещающим знаком».
public struct QuietIconButtonStyle: ButtonStyle {
    private let size: CGFloat

    public init(size: CGFloat = 28) {
        self.size = size
    }

    public func makeBody(configuration: Configuration) -> some View {
        QuietIconBody(configuration: configuration, size: size)
    }
}

private struct QuietIconBody: View {
    let configuration: ButtonStyleConfiguration
    let size: CGFloat
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .foregroundStyle(.secondary)
            .frame(width: size, height: size)
            .background(Circle().fill(Color.primary.opacity(configuration.isPressed ? 0.14 : (hovering ? 0.08 : 0))))
            .contentShape(Circle())
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { hovering = $0 }
    }
}

/// Кнопка-ссылка (тихая, без рамки): «Весь журнал», «Что изменится». Своя по той же причине, что и `QuietIconButtonStyle`.
public struct QuietLinkButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        QuietLinkBody(configuration: configuration)
    }
}

private struct QuietLinkBody: View {
    let configuration: ButtonStyleConfiguration
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .foregroundStyle(hovering ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.primary.opacity(configuration.isPressed ? 0.10 : 0)))
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { hovering = $0 }
    }
}

/// Выпадающий выбор значения (как «Разрешение» в «Системных настройках → Дисплеи»): в программе — системный, на листе — рисованная
/// копия (системный `ImageRenderer` рисует «запрещающим знаком»). Выбор того же значения ничего не вызывает.
public struct PanoPopUp<ID: Hashable & Sendable>: View {
    public struct Item: Identifiable {
        public var id: ID
        public var title: String
        /// Что пишет сама кнопка, когда выбран этот пункт: в тесном месте «1280×800» вместо обрезанного «1280×800 · Reti…». `nil` — весь
        /// текст пункта.
        public var short: String?

        public init(id: ID, title: String, short: String? = nil) {
            self.id = id
            self.title = title
            self.short = short
        }
    }

    private let items: [Item]
    private let selection: ID?
    private let accessibilityLabel: String
    /// Ширина кнопки. `nil` — по содержимому: у системного списка это ширина САМОГО ДЛИННОГО пункта, а не выбранного (замер
    /// 21.10.2026: список разрешений — 261 pt при любой ширине карточки, и карточки мониторов налезали друг на друга). В тесных местах
    /// ширину задавать: кнопка показывает выбранное (длинное — с многоточием), а полный текст пунктов виден в открытом меню.
    private let width: CGFloat?
    private let onSelect: (ID) -> Void
    @Environment(\.staticRender) private var staticRender
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize

    public init(items: [Item], selection: ID?, accessibilityLabel: String, width: CGFloat? = nil, onSelect: @escaping (ID) -> Void) {
        self.items = items
        self.selection = selection
        self.accessibilityLabel = accessibilityLabel
        self.width = width
        self.onSelect = onSelect
    }

    public var body: some View {
        if staticRender {
            drawn
        } else if let width {
            live.frame(width: width, alignment: .leading)
        } else {
            live.fixedSize()
        }
    }

    private var live: some View {
        Picker(accessibilityLabel, selection: Binding(
            get: { selection },
            set: { chosen in if let chosen, chosen != selection { onSelect(chosen) } }
        )) {
            ForEach(items) { item in
                Text(item.title).tag(Optional(item.id))
            }
        } currentValueLabel: {
            Text(shown)
        }
        .pickerStyle(.menu)
        .labelsHidden()
    }

    private var shown: String {
        items.first { $0.id == selection }.map { $0.short ?? $0.title } ?? "—"
    }

    /// Двойник системной кнопки-списка: значение и стрелки «вверх-вниз», тонкий край; заданной ширины — как живая (стрелки у края).
    @ViewBuilder
    private var drawn: some View {
        let small = controlSize == .small || controlSize == .mini
        let title = Text(shown)
            .font(.system(size: small ? 11 : 12.5))
            .lineLimit(1)
        let chevrons = Image(systemName: "chevron.up.chevron.down")
            .font(.system(size: small ? 7.5 : 8.5, weight: .bold))
            .foregroundStyle(.secondary)
        let row = HStack(spacing: 6) {
            title
            if width != nil { Spacer(minLength: 4) }
            chevrons
        }
        .padding(.leading, small ? 7 : 9)
        .padding(.trailing, small ? 6 : 7)
        .frame(height: small ? 20 : 22)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5))
        .opacity(isEnabled ? 1 : 0.5)
        if let width {
            row.frame(width: width)
        } else {
            row.fixedSize()
        }
    }
}

/// Поле ввода (имя расстановки): в программе — системное, на листе — рисованная копия с тем же текстом.
public struct PanoTextField: View {
    @Binding private var text: String
    private let prompt: String
    /// Поле получает фокус, как только появилось (переименование: набирать можно сразу, без щелчка в поле).
    private let autoFocus: Bool
    private let onSubmit: () -> Void
    @Environment(\.staticRender) private var staticRender
    @FocusState private var focused: Bool

    public init(text: Binding<String>, prompt: String, autoFocus: Bool = false, onSubmit: @escaping () -> Void) {
        self._text = text
        self.prompt = prompt
        self.autoFocus = autoFocus
        self.onSubmit = onSubmit
    }

    public var body: some View {
        if staticRender {
            Text(text.isEmpty ? prompt : text)
                .font(.system(size: 13))
                .foregroundStyle(text.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .padding(.horizontal, 7)
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 1.5))
        } else {
            TextField(prompt, text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(onSubmit)
                .onAppear { if autoFocus { focused = true } }
        }
    }
}

/// Значение, кратное шагу, без хвоста двоичной дроби: шаг меньше единицы (0,05) — через целое «шагов на единицу» (20), иначе
/// `0.15000000000000002` попадало бы в файл настроек и в подписи.
public enum Quantize {
    public static func toStep(_ value: Double, _ step: Double) -> Double {
        guard step > 0, value.isFinite else { return value }
        if step < 1 {
            let perUnit = (1 / step).rounded()
            return (value * perUnit).rounded() / perUnit
        }
        return (value / step).rounded() * step
    }
}
