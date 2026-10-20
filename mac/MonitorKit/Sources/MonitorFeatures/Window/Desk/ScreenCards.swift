import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Карточки экранов: имя, место и размер; яркость (системный ползунок с солнцами, как в «Системных настройках → Дисплеи»); рабочие
// столы ЭТОГО экрана по порядку Mission Control — у каждого экрана macOS свои столы — со значками приложений из системы.
// Открытый стол отмечен, строка стола показывает его окна на плитке экрана (повторное нажатие — вернуться к открытому).
// Яркость — затемнение картинки поверх экрана: подсветкой самих панелей программа управлять не может (они не отвечают на
// команды, правая идёт через DisplayLink).
// ═══════════════════════════════════════════════════════════════════════════════

struct ScreenCards: View {
    let model: AppModel

    var body: some View {
        let monitors = Self.ordered(model.canvas.monitors)
        if !monitors.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 214, maximum: 380), spacing: 14, alignment: .top)], spacing: 14) {
                    ForEach(monitors) { monitor in
                        ScreenCard(model: model, monitor: monitor, desktops: model.canvas.desktops(for: monitor.slot))
                    }
                }
                HintLine(text: "Яркость здесь — затемнение картинки поверх экрана: подсветкой самих панелей программа управлять не может.")
            }
        }
    }

    /// Внешние экраны слева направо, встроенный — последним.
    static func ordered(_ monitors: [CanvasMonitor]) -> [CanvasMonitor] {
        let external = monitors.filter { !$0.isBuiltIn }.sorted { ($0.bounds.minX, $0.bounds.minY) < ($1.bounds.minX, $1.bounds.minY) }
        return external + monitors.filter(\.isBuiltIn)
    }
}

/// Карточка одного экрана. Открыта наружу для листов состояний: они рисуют карточки с разными столами по отдельности.
public struct ScreenCard: View {
    let model: AppModel
    let monitor: CanvasMonitor
    let desktops: ScreenDesktops?

    public init(model: AppModel, monitor: CanvasMonitor, desktops: ScreenDesktops?) {
        self.model = model
        self.monitor = monitor
        self.desktops = desktops
    }

    public var body: some View {
        // Выключенный и неподключённый экран — только шапка: «не подключён» уже сказано подписью под именем.
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 14) {
                header
                if monitor.presence == .active {
                    brightness
                    DesktopList(model: model, slot: monitor.slot, desktops: desktops)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: monitor.isBuiltIn ? PanoIcon.builtInDisplay : PanoIcon.externalDisplay)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(monitor.isGhost ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(monitor.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    /// «левая · 2048 × 1280», «правая · ждём».
    private var subtitle: String {
        let state: String = switch monitor.presence {
        case .active: RussianText.size(Int(monitor.bounds.width.rounded()), Int(monitor.bounds.height.rounded()))
        case .inactive: "выключен"
        case .ghost(let waiting): waiting == nil ? "не подключён" : "ждём"
        }
        return "\(monitor.slot.rawValue) · \(state)"
    }

    /// Только у подключённого экрана: затемнять нечего, а ползунок, который нельзя двинуть, — лишний шум.
    private var brightness: some View {
        let slot = monitor.slot
        let value = model.brightness(for: slot)
        return HStack(spacing: 10) {
            PanoSlider(
                value: Binding(
                    get: { Double(model.brightness(for: slot)) },
                    set: { model.setBrightness(Int($0.rounded()), for: slot, persist: false) }
                ),
                in: Double(AppModel.minimumBrightness)...100,
                step: Double(DimmingRules.step),
                showsSuns: true,
                accessibilityLabel: "Яркость экрана \(monitor.name)",
                valueText: { "\(Int($0.rounded())) процентов" },
                onEditingChanged: { editing in
                    if !editing { model.persistDimming() }
                }
            )
            .registerFrame("brightness.\(slot.rawValue)")
            Text("\(value) %")
                .font(Typo.number(12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
                .contentTransition(.numericText())
        }
    }
}

/// Рабочие столы экрана по порядку: номер (открытый — залит цветом акцента), значки приложений, «пусто». Строка показывает
/// окна этого стола на плитке. Ниже — окна «на всех столах» и те, чей стол неизвестен.
struct DesktopList: View {
    let model: AppModel
    let slot: SlotID
    let desktops: ScreenDesktops?

    private static let maxRows = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)
            if let desktops, !desktops.desktops.isEmpty {
                ForEach(desktops.desktops.prefix(Self.maxRows)) { desktop in
                    row(desktop)
                }
                if desktops.desktops.count > Self.maxRows {
                    Text("и ещё \(desktops.desktops.count - Self.maxRows) \(RussianText.plural(desktops.desktops.count - Self.maxRows, one: "стол", few: "стола", many: "столов"))")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 30)
                }
                if !desktops.everywhere.isEmpty {
                    extraRow("На всех столах", apps: desktops.everywhere)
                }
                if !desktops.unknown.isEmpty {
                    extraRow(desktops.desktops.contains(where: { $0.number != nil }) ? "Стол неизвестен" : "Где-то ещё", apps: desktops.unknown)
                }
            } else if let desktops, !desktops.unknown.isEmpty || !desktops.everywhere.isEmpty {
                extraRow("Где-то ещё", apps: desktops.unknown + desktops.everywhere)
            } else {
                Text("Окон не видно")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: String {
        guard let desktops, desktops.desktops.contains(where: { $0.number != nil || $0.kind == .fullScreen }) else { return "Сейчас на экране" }
        return desktops.sharedAcrossScreens ? "Рабочие столы (общие для всех экранов)" : "Рабочие столы"
    }

    @ViewBuilder
    private func row(_ desktop: DesktopOnScreen) -> some View {
        if desktop.number != nil || desktop.kind == .fullScreen {
            let viewed = model.viewedDesktops[slot] == desktop.id
            Button {
                model.viewDesktop(desktop.id, on: slot)
            } label: {
                HStack(spacing: 8) {
                    DesktopBadge(desktop: desktop, viewed: viewed)
                    AppIconRow(apps: desktop.apps, icons: model.icons, size: 18, limit: 5, empty: "пусто")
                    Spacer(minLength: 4)
                    if desktop.isCurrent {
                        Text("открыт")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    } else if viewed {
                        Text("показан")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Palette.orange)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(viewed ? 0.07 : 0)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(viewed ? "Вернуть плитке экрана открытый стол" : "Показать окна этого стола на плитке экрана")
            .accessibilityLabel(accessibility(desktop, viewed: viewed))
            .accessibilityAddTraits(viewed ? .isSelected : [])
            .registerFrame("desk.row.\(slot.rawValue).\(desktop.id)")
        } else {
            // Стол без номера (столов не знаем): просто окна на экране сейчас. Не кнопка — показывать на плитке нечего другого,
            // а выключенная кнопка рисовала бы значки бледными, как будто окна недоступны.
            HStack(spacing: 8) {
                AppIconRow(apps: desktop.apps, icons: model.icons, size: 18, limit: 5, empty: "окон не видно")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(desktop.isEmpty ? "Сейчас на экране окон не видно" : "Сейчас на экране: \(RussianText.windows(desktop.windowCount))")
            .registerFrame("desk.row.\(slot.rawValue).\(desktop.id)")
        }
    }

    private func extraRow(_ title: String, apps: [AppOnScreen]) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize()
            AppIconRow(apps: apps, icons: model.icons, size: 16, limit: 5, empty: "")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(RussianText.windows(apps.reduce(0) { $0 + $1.windows }))")
    }

    private func accessibility(_ desktop: DesktopOnScreen, viewed: Bool) -> String {
        var text = DesktopNames.long(desktop).capitalizedFirst
        if desktop.isCurrent { text += ", открыт" } else if viewed { text += ", показан на плитке" }
        text += desktop.isEmpty ? ", пусто" : ", \(RussianText.windows(desktop.windowCount))"
        return text
    }
}

/// Номер стола в скруглённом квадрате; у стола во весь экран — знак «во весь экран». Открытый стол залит цветом акцента.
private struct DesktopBadge: View {
    let desktop: DesktopOnScreen
    let viewed: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        ZStack {
            shape.fill(desktop.isCurrent ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(0.08)))
            if viewed, !desktop.isCurrent {
                shape.strokeBorder(Palette.orange, lineWidth: 1.5)
            }
            switch desktop.kind {
            case .regular(let number):
                Text(number.map(String.init) ?? "•")
                    .font(Typo.number(11, weight: .semibold))
                    .foregroundStyle(desktop.isCurrent ? AnyShapeStyle(Color.white) : AnyShapeStyle(.secondary))
            case .fullScreen:
                Image(systemName: PanoIcon.fullScreen)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(desktop.isCurrent ? AnyShapeStyle(Color.white) : AnyShapeStyle(.secondary))
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }
}

/// Значки приложений в строку (не внахлёст: внахлёст они читались как один размытый значок), «+N», если не поместились.
struct AppIconRow: View {
    let apps: [AppOnScreen]
    let icons: any AppIconProviding
    var size: CGFloat = 18
    var limit = 5
    var empty = ""

    var body: some View {
        if apps.isEmpty {
            if !empty.isEmpty {
                Text(empty)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        } else {
            HStack(spacing: 3) {
                ForEach(apps.prefix(limit)) { app in
                    AppIconView(bundleID: app.bundleID, size: size, icons: icons)
                }
                if apps.count > limit {
                    Text("+\(apps.count - limit)")
                        .font(Typo.number(11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 2)
                }
            }
        }
    }
}
