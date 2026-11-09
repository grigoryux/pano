import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Карточка профиля в блоке «Профили» (владелец 09.11.2026): картинка — мониторы ЭТОГО набора (подключённые, в тех же местах, что на
// схеме «Сейчас на мониторах») и окна профиля на них, нарисованные ТЕМ ЖЕ механизмом, что схема (`MiniWindow` + `IconPlacement`):
// плашка со строкой заголовка и тонким краем, настоящий значок приложения из системы в видимой части окна — не больше окна и не
// вылезает за край; крошечное окно — без значка; большие окна сзади, мелкие спереди. Свёрнутые окна не рисуются, окно во весь экран —
// весь экран. Окна разных рабочих столов на одной плитке легли бы друг на друга кашей, поэтому у каждого монитора — один стол: открытый
// сейчас, если у профиля там есть окна, иначе стол, где у профиля больше всего окон (окна без известного стола видны всегда).
//
// Под картинкой — имя (у выбранного — «✓» и обводка цветом акцента), «9 окон на 4 столах» и «···» (меню карточки, `ProfileMenu`).
// Нажатие на карточку — профиль целиком (`.applyArrangement`; на выбранную — то же, что «Вернуть»); пока идёт — на картинке «Включаю…».
// «Переименовать…» ставит поле имени прямо на карточку (Return — сохранить, Esc — отмена). Последняя карточка ряда — «Новый профиль».
// ═══════════════════════════════════════════════════════════════════════════════

extension ArrangementInfo {
    /// «9 окон на 4 столах» — строка карточки профиля и подсказки.
    public var summary: String { Self.summary(windows: windowCount, desktops: desktops) }

    /// «9 окон на 4 столах»; столы неизвестны или стол один — только окна.
    public static func summary(windows: Int, desktops: Int?) -> String {
        var text = RussianText.windows(windows)
        if let desktops, desktops > 1 {
            text += " на \(desktops) \(RussianText.plural(desktops, one: "столе", few: "столах", many: "столах"))"
        }
        return text
    }
}

// MARK: - Как выглядит профиль

/// Вид профиля — одно решение у карточки на странице и у капсулы в панели из строки меню: выбран ли, занят ли, можно ли нажать и что
/// сказать при наведении и озвучке.
struct ProfileLook: Equatable {
    var selected: Bool
    /// С этим профилем сейчас что-то делают по нажатию.
    var busy: Bool
    /// Надпись занятого профиля: «Включаю…», «Возвращаю…», «Запоминаю…».
    var busyTitle: String?
    /// Нажатие сейчас дойдёт.
    var enabled: Bool
    /// Не нажать надолго (нет доступа к окнам, мониторы меняются), а не на время чужого действия: карточка бледнее.
    var dimmed: Bool
    var help: String
    var accessibilityLabel: String

    static func make(item: ArrangementInfo, canApply: Bool, hint: String?, applying: ArrangementApply?, activity: Activity?) -> ProfileLook {
        let busy = activity != nil && applying?.id == item.id
        let busyTitle = busy ? applying?.title : nil
        let help: String
        if let busyTitle {
            help = busyTitle
        } else if !canApply, let hint {
            help = hint
        } else if item.isActive {
            help = "Вернуть всё, как в профиле «\(item.name)» · \(item.summary)"
        } else {
            help = "Включить профиль «\(item.name)» · \(item.summary)"
        }
        var label = "Профиль «\(item.name)», \(item.summary)"
        if let busyTitle {
            label += ", " + busyTitle.lowercased()
        } else if item.isActive {
            label += ", включён"
        }
        return ProfileLook(
            selected: item.isActive, busy: busy, busyTitle: busyTitle, enabled: canApply && activity == nil, dimmed: !canApply,
            help: help, accessibilityLabel: label)
    }
}

// MARK: - Картинка профиля

/// Картинка профиля в точках картинки: плитки мониторов и окна профиля сзади наперёд со значками. Чистое значение: тест проверяет, что
/// значок каждого окна лежит внутри окна, а окно — внутри своей плитки.
struct ProfilePicture: Equatable {
    struct Tile: Equatable {
        var monitor: CanvasMonitor
        var rect: CGRect
    }

    struct Window: Equatable, Identifiable {
        var id: String
        var bundleID: String?
        var slot: SlotID
        var rect: CGRect
        /// Где значок и какого размера; `nil` — окно слишком мало или закрыто окнами спереди.
        var icon: IconPlacement.Spot?
    }

    var tiles: [Tile] = []
    /// Сзади наперёд: большие сзади, мелкие спереди.
    var windows: [Window] = []

    /// Значок на картинке — не крупнее этого (на схеме — 28: картинка втрое мельче схемы).
    static let iconCap: CGFloat = 18
    /// Мельче значок не читается — окну без места под такой значок значка нет.
    static let iconMinimum: CGFloat = 8

    /// - Parameters:
    ///   - monitors: мониторы схемы; на картинке — подключённые и видимые (второй вход монитора картинки не показывает).
    ///   - desks: рабочие столы экранов — какой открыт сейчас и порядок Mission Control.
    static func make(
        windows: [ArrangementWindow], monitors: [CanvasMonitor], desks: DesksSnapshot, size: CGSize, padding: CGFloat = 4
    ) -> ProfilePicture {
        let shown = monitors.filter { $0.presence == .active && $0.duplicateOf == nil }
        let bounds = shown.reduce(CGRect.null) { $0.union($1.bounds) }
        guard !bounds.isNull, bounds.width > 0, bounds.height > 0, size.width > 0, size.height > 0 else { return ProfilePicture() }
        let transform = CanvasTransform(bounds: bounds, fitting: size, padding: padding)
        var picture = ProfilePicture()
        var placed: [Window] = []
        for monitor in shown {
            let tile = transform.canvasRect(monitor.bounds)
            picture.tiles.append(Tile(monitor: monitor, rect: tile))
            let own = windows.filter { $0.slot == monitor.slot && !$0.isMinimized }
            let screen = desks.screen(for: monitor.slot)
            let desktop = shownDesktop(own, open: screen?.current?.id, order: screen?.desktops.map(\.id) ?? [])
            for window in own where window.desktopID == nil || window.desktopID == desktop {
                let screenRect = monitor.bounds
                let global = window.isFullScreen ? screenRect : CGRect(
                    x: screenRect.minX + window.fraction.minX * screenRect.width, y: screenRect.minY + window.fraction.minY * screenRect.height,
                    width: window.fraction.width * screenRect.width, height: window.fraction.height * screenRect.height)
                let rect = transform.canvasRect(global).intersection(tile)
                guard !rect.isNull, rect.width >= 3, rect.height >= 3 else { continue }
                placed.append(Window(id: window.id, bundleID: window.bundleID, slot: monitor.slot, rect: rect))
            }
        }
        // Большие сзади, мелкие спереди (при равной площади — по порядку записей).
        let ordered = placed.enumerated().sorted { lhs, rhs in
            let left = lhs.element.rect.width * lhs.element.rect.height
            let right = rhs.element.rect.width * rhs.element.rect.height
            if left != right { return left > right }
            return lhs.offset < rhs.offset
        }.map(\.element)
        let spots = IconPlacement.spots(
            for: ordered.map(\.rect), maxSize: { min(min($0.width, $0.height) * 0.55, iconCap) }, minSize: iconMinimum)
        picture.windows = zip(ordered, spots).map { window, spot in
            var copy = window
            copy.icon = spot
            return copy
        }
        return picture
    }

    /// Какой стол монитора показать: открытый сейчас, если у профиля там есть окна; иначе тот, где у профиля больше всего окон (при
    /// равенстве — раньше по порядку Mission Control, затем по порядку записей). Столы окон неизвестны — `nil` (видны все окна).
    static func shownDesktop(_ windows: [ArrangementWindow], open: String?, order: [String]) -> String? {
        let known = windows.compactMap(\.desktopID)
        guard !known.isEmpty else { return nil }
        if let open, known.contains(open) { return open }
        var counts: [String: Int] = [:]
        var firstSeen: [String: Int] = [:]
        for (index, desktop) in known.enumerated() {
            counts[desktop, default: 0] += 1
            if firstSeen[desktop] == nil { firstSeen[desktop] = index }
        }
        return counts.keys.min { lhs, rhs in
            let (left, right) = (counts[lhs] ?? 0, counts[rhs] ?? 0)
            if left != right { return left > right }
            let (leftPlace, rightPlace) = (order.firstIndex(of: lhs) ?? .max, order.firstIndex(of: rhs) ?? .max)
            if leftPlace != rightPlace { return leftPlace < rightPlace }
            return (firstSeen[lhs] ?? 0) < (firstSeen[rhs] ?? 0)
        }
    }
}

/// Картинка профиля: плитки мониторов (как на схеме, без подписей — на такой величине они не читаются) и окна профиля мини-окнами схемы.
struct ProfileThumbnail: View {
    let picture: ProfilePicture
    let icons: any AppIconProviding
    /// Начало имён рамок для тестов: «profile.<номер>» → «profile.<номер>.window.<окно>», «….icon.<окно>».
    let frameID: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(picture.tiles, id: \.monitor.slot) { tile in
                MonitorTileFace(
                    monitor: tile.monitor, size: tile.rect.size,
                    cornerRadius: min(4, max(2, min(tile.rect.width, tile.rect.height) * 0.08)))
                    .position(x: tile.rect.midX, y: tile.rect.midY)
            }
            ForEach(picture.windows) { window in
                MiniWindow(
                    bundleID: window.bundleID, rect: window.rect, icon: window.icon, icons: icons,
                    frameID: "\(frameID).window.\(window.id)", iconFrameID: "\(frameID).icon.\(window.id)")
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Карточка профиля

struct ProfileCard: View {
    let model: AppModel
    let item: ArrangementInfo
    @State private var hovering = false

    /// Высота картинки и поля карточки.
    static let thumbnailHeight: CGFloat = 96
    static let padding: CGFloat = 10

    var body: some View {
        let look = ProfileLook.make(
            item: item, canApply: model.canApplyArrangement, hint: model.applyArrangementHint, applying: model.applyingArrangement,
            activity: model.activity)
        if model.renamingArrangement == item.id {
            renaming(look)
        } else {
            card(look)
        }
    }

    // MARK: Обычный вид

    private func card(_ look: ProfileLook) -> some View {
        ZStack(alignment: .bottomTrailing) {
            Button {
                model.tapProfileCard(item.id)
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    thumbnail(look)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            if look.selected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(Color.accentColor)
                            }
                            Text(item.name)
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        Text(item.summary)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    // Справа — место под «···»: имя не уходит под кнопку.
                    .padding(.trailing, ProfileMoreButton.side + 4)
                    .registerFrame("profile.\(item.id).title")
                }
                .padding(Self.padding)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .buttonStyle(ProfileCardStyle(selected: look.selected, hovering: hovering && look.enabled))
            .disabled(!look.enabled)
            .help(look.help)
            .accessibilityLabel(look.accessibilityLabel)
            .accessibilityAddTraits(look.selected ? .isSelected : [])
            .registerFrame("profile.\(item.id)")
            ProfileMoreButton(model: model, item: item, open: model.profileMenu == item.id)
                .padding(7)
        }
        .opacity(look.dimmed && !look.busy ? 0.6 : 1)
        .onHover { hovering = $0 }
    }

    /// Картинка на мягкой подложке; пока с профилем что-то делают — поверх неё «Включаю…».
    private func thumbnail(_ look: ProfileLook) -> some View {
        GeometryReader { proxy in
            ProfileThumbnail(
                picture: ProfilePicture.make(windows: item.windows, monitors: model.canvas.monitors, desks: model.canvas.desks, size: proxy.size),
                icons: model.icons, frameID: "profile.\(item.id)")
        }
        .frame(height: Self.thumbnailHeight)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.035)))
        .overlay {
            if let title = look.busyTitle {
                BusyCapsule(title: title)
                    .registerFrame("profile.\(item.id).busy")
            }
        }
        .registerFrame("profile.\(item.id).picture")
    }

    // MARK: Поле имени

    /// «Переименовать…»: поле имени прямо на карточке, под картинкой. Return — сохранить, Esc — отмена; плохое имя — почему, под полем.
    private func renaming(_ look: ProfileLook) -> some View {
        let draft = Binding(get: { model.arrangementDraft }, set: { model.arrangementDraft = $0 })
        let problem = renameProblem
        return VStack(alignment: .leading, spacing: 8) {
            thumbnail(look)
            PanoTextField(text: draft, prompt: item.name, autoFocus: true, onSubmit: { model.commitRename() })
                .accessibilityLabel("Новое имя профиля «\(item.name)»")
                .registerFrame("profile.\(item.id).name")
            if let problem {
                Text(problem)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.orangeText)
                    .fixedSize(horizontal: false, vertical: true)
                    .registerFrame("profile.\(item.id).nameProblem")
            }
            HStack(spacing: 8) {
                Button("Сохранить") { model.commitRenameTapped() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(problem != nil)
                    .registerFrame("profile.\(item.id).saveName")
                Button("Отмена") { model.cancelRename() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    // Esc в поле отменяет имя, а не закрывает правую панель.
                    .keyboardShortcut(.cancelAction)
                    .registerFrame("profile.\(item.id).cancelName")
            }
        }
        .padding(Self.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ProfileCardSurface(selected: look.selected, hovering: false, pressed: false))
        .registerFrame("profile.\(item.id)")
    }

    /// Чем плохо набранное имя — пока набирают (пустое не ругаем: его скажет «Сохранить»).
    private var renameProblem: String? {
        let name = model.arrangementDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return AppModel.renameProblem(name, id: item.id, among: model.arrangements)
    }
}

/// «···» на карточке: меню профиля (`ProfileMenu`). Постоянная мягкая подложка — кнопку видно и без наведения; открытое меню — цветом акцента.
struct ProfileMoreButton: View {
    let model: AppModel
    let item: ArrangementInfo
    let open: Bool

    static let side: CGFloat = 26

    var body: some View {
        Button {
            model.toggleProfileMenu(item.id)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .bold))
                .frame(width: Self.side, height: Self.side)
        }
        .buttonStyle(MoreButtonStyle(open: open))
        .help("Запомнить сюда, переименовать, удалить")
        .accessibilityLabel("Ещё действия с профилем «\(item.name)»")
        .profileMenuAnchor(item.id)
        .registerFrame("profile.\(item.id).more")
    }
}

private struct MoreButtonStyle: ButtonStyle {
    let open: Bool

    func makeBody(configuration: Configuration) -> some View {
        MoreButtonBody(configuration: configuration, open: open)
    }
}

private struct MoreButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let open: Bool
    @State private var hovering = false

    var body: some View {
        let fill: AnyShapeStyle = open
            ? AnyShapeStyle(Color.accentColor.opacity(0.18))
            : AnyShapeStyle(Color.primary.opacity(configuration.isPressed ? 0.16 : (hovering ? 0.11 : 0.06)))
        configuration.label
            .foregroundStyle(open ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
            .background(Circle().fill(fill))
            .contentShape(Circle())
            .onHover { hovering = $0 }
    }
}

/// «Включаю…» поверх картинки занятой карточки.
private struct BusyCapsule: View {
    let title: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(scheme == .dark ? Color(hex: 0x2C2D31).opacity(0.94) : Color.white.opacity(0.94)))
            .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1).allowsHitTesting(false))
    }
}

/// Подложка карточки профиля — вкладыш на подложке блока: у выбранной — мягкий цвет акцента и обводка им же.
struct ProfileCardSurface: View {
    let selected: Bool
    let hovering: Bool
    let pressed: Bool
    @Environment(\.colorScheme) private var scheme

    static let radius: CGFloat = 14

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        let dark = scheme == .dark
        let base = dark ? 0.05 : 0.035
        let lift = pressed ? 0.06 : (hovering ? 0.03 : 0)
        ZStack {
            if selected {
                shape.fill(Color.accentColor.opacity((dark ? 0.16 : 0.08) + lift))
                shape.strokeBorder(Color.accentColor, lineWidth: 2)
            } else {
                shape.fill(dark ? Color.white.opacity(base + lift) : Color.black.opacity(base + lift))
                shape.strokeBorder(Palette.hairline, lineWidth: 1)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct ProfileCardStyle: ButtonStyle {
    let selected: Bool
    let hovering: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(ProfileCardSurface(selected: selected, hovering: hovering, pressed: configuration.isPressed))
            .contentShape(RoundedRectangle(cornerRadius: ProfileCardSurface.radius, style: .continuous))
    }
}

// MARK: - «Новый профиль»

/// Последняя карточка ряда: пунктир, «+», «Новый профиль» и «запомнит, как всё стоит сейчас». Нажатие — поле имени прямо в карточке и
/// «Создать» (Return тоже создаёт, Esc — отмена); пустое имя — по порядку («Третий»: оно и стоит в пустом поле серым). Нельзя сейчас
/// (второй вход не решён, нет доступа к окнам) — «+» и название бледные, а почему — подпись карточки.
struct NewProfileCard: View {
    let model: AppModel
    @State private var hovering = false

    static let caption = "запомнит, как всё стоит сейчас"

    var body: some View {
        if model.newProfileOpen {
            editor
        } else {
            button
        }
    }

    /// Можно — кнопка; нельзя сейчас (нет доступа, второй вход не решён, идёт другое действие) — то же лицо без кнопки: подпись «почему»
    /// остаётся читаемой (погашенная системой кнопка выцвела бы целиком), бледнее — только «+» и название.
    @ViewBuilder
    private var button: some View {
        let busy = model.activity == .savingArrangement
        let hint = model.newProfileHint
        let caption = busy ? Activity.savingArrangement.title : (hint ?? Self.caption)
        if hint == nil, model.activity == nil {
            Button {
                model.beginNewProfile()
            } label: {
                face(caption: caption, busy: false, dimmed: false, highlighted: hovering)
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help("Запомнить, как стоят мониторы и окна, новым профилем")
            .accessibilityLabel("Новый профиль: \(Self.caption)")
            .registerFrame("profiles.new")
        } else {
            face(caption: caption, busy: busy, dimmed: hint != nil, highlighted: false)
                .help(hint ?? caption)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(busy ? Activity.savingArrangement.title : "Новый профиль — сейчас нельзя: \(caption)")
                .registerFrame("profiles.new")
        }
    }

    private func face(caption: String, busy: Bool, dimmed: Bool, highlighted: Bool) -> some View {
        VStack(spacing: 5) {
            Group {
                Image(systemName: busy ? PanoIcon.busy : "plus")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(.secondary)
                Text("Новый профиль")
                    .font(.system(size: 13, weight: .semibold))
            }
            .opacity(dimmed ? 0.45 : 1)
            Text(caption)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .registerFrame("profiles.new.caption")
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minHeight: NewProfileCard.minHeight)
        .background(dashedSurface(highlighted: highlighted))
        .contentShape(RoundedRectangle(cornerRadius: ProfileCardSurface.radius, style: .continuous))
    }

    /// Высота карточки без поля имени — как у карточки профиля (картинка, имя и строка), чтобы ряд был ровным, даже если «Новый
    /// профиль» в нём один.
    static var minHeight: CGFloat { ProfileCard.thumbnailHeight + ProfileCard.padding * 2 + 8 + 32 }

    private var editor: some View {
        let draft = Binding(get: { model.newProfileDraft }, set: { model.newProfileDraft = $0 })
        let problem = model.newProfileNameProblem(model.newProfileDraft)
        return VStack(spacing: 8) {
            Text("Новый профиль")
                .font(.system(size: 13, weight: .semibold))
            PanoTextField(text: draft, prompt: model.nextArrangementName(), autoFocus: true, onSubmit: { model.commitNewProfile() })
                .accessibilityLabel("Имя нового профиля")
                .registerFrame("profiles.new.name")
            if let problem {
                Text(problem)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.orangeText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .registerFrame("profiles.new.problem")
            }
            HStack(spacing: 8) {
                Button("Создать") { model.commitNewProfile() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(problem != nil || model.activity != nil)
                    .registerFrame("profiles.new.create")
                Button("Отмена") { model.cancelNewProfile() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    // Esc в поле закрывает его, а не правую панель.
                    .keyboardShortcut(.cancelAction)
                    .registerFrame("profiles.new.cancel")
            }
            Text(Self.caption)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minHeight: Self.minHeight)
        .background(dashedSurface(highlighted: true))
        .registerFrame("profiles.new")
    }

    private func dashedSurface(highlighted: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: ProfileCardSurface.radius, style: .continuous)
        return ZStack {
            shape.fill(Color.primary.opacity(highlighted ? 0.035 : 0))
            shape.strokeBorder(Palette.neutral.opacity(0.55), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Сетка карточек

/// Карточки профилей рядом с переносом: колонок столько, сколько влезает карточек не уже `minWidth`; карточка не шире `maxWidth` (одна
/// карточка не растягивается на весь блок, а новая карточка не меняет ширину прежних); высота ряда — по самой высокой карточке, все
/// карточки ряда — одной высоты.
struct ProfileGrid: Layout {
    var minWidth: CGFloat = 228
    var maxWidth: CGFloat = 268
    var spacing: CGFloat = 12

    func columns(for width: CGFloat) -> Int {
        guard width.isFinite else { return 2 }
        return max(1, Int((width + spacing) / (minWidth + spacing)))
    }

    func cellWidth(for width: CGFloat, columns: Int) -> CGFloat {
        guard width.isFinite else { return maxWidth }
        return max(min(minWidth, width), min(maxWidth, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)))
    }

    private func rows(_ count: Int, columns: Int) -> [Range<Int>] {
        stride(from: 0, to: count, by: columns).map { $0..<min($0 + columns, count) }
    }

    private func heights(_ subviews: Subviews, rows: [Range<Int>], cell: CGFloat) -> [CGFloat] {
        rows.map { row in subviews[row].map { $0.sizeThatFits(ProposedViewSize(width: cell, height: nil)).height }.max() ?? 0 }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? (maxWidth * 2 + spacing)
        let columns = columns(for: width)
        let rows = rows(subviews.count, columns: columns)
        let heights = heights(subviews, rows: rows, cell: cellWidth(for: width, columns: columns))
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(heights.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columns = columns(for: bounds.width)
        let cell = cellWidth(for: bounds.width, columns: columns)
        let rows = rows(subviews.count, columns: columns)
        var y = bounds.minY
        for (row, height) in zip(rows, heights(subviews, rows: rows, cell: cell)) {
            for (column, index) in row.enumerated() {
                subviews[index].place(
                    at: CGPoint(x: bounds.minX + CGFloat(column) * (cell + spacing), y: y),
                    proposal: ProposedViewSize(width: cell, height: height))
            }
            y += height + spacing
        }
    }
}
