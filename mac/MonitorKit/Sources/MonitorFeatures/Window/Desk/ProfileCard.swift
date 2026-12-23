import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Карточка профиля в блоке «Профили» (владелец 09.11.2026): картинка — мониторы ЭТОГО набора, в тех же местах, что на макете (и того, что
// ещё не подключился: картинка — память о столе, она не меняется от того, что монитор опаздывает), и окна профиля на них, нарисованные
// ТЕМ ЖЕ механизмом, что макет (`MiniWindow` + `IconPlacement`):
// плашка со строкой заголовка и тонким краем, настоящий значок приложения из системы в видимой части окна — не больше окна и не
// вылезает за край; крошечное окно — без значка; большие окна сзади, мелкие спереди. Свёрнутые окна не рисуются, окно во весь экран —
// весь экран. Окна разных рабочих столов на одной плитке легли бы друг на друга кашей, поэтому у каждого монитора — один стол: открытый
// сейчас, если у профиля там есть окна, иначе стол, где у профиля больше всего окон (окна без известного стола видны всегда).
//
// Карточка — картинка на мягкой подложке, под ней имя, «9 окон на 4 столах» и «···» (меню карточки, `ProfileMenu`), как альбом в «Фото»;
// у выбранного — кольцо цветом акцента вокруг картинки. Нажатие — профиль целиком (`.applyArrangement`; на выбранную — то же, что
// «Вернуть»); пока идёт — на картинке «Включаю…». «Переименовать…» ставит поле на место имени (Return или ✓ — сохранить, Esc или ✕ —
// отмена). Последняя карточка ряда — «Новый профиль».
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

/// Картинка профиля в точках картинки: те же корпуса мониторов, что на макете, и окна профиля сзади наперёд со значками. Чистое значение:
/// тест проверяет, что значок каждого окна лежит внутри окна, а окно — внутри экрана своего монитора.
struct ProfilePicture: Equatable {
    var layout: StageLayout
    /// Сзади наперёд: большие сзади, мелкие спереди.
    var windows: [StageWindow] = []

    /// - Parameters:
    ///   - monitors: мониторы макета; на картинке — весь набор, кроме второго входа (картинки на нём нет) и выключенного экрана (закрытая
    ///     крышка — это другой набор).
    ///   - desks: рабочие столы экранов — какой открыт сейчас и порядок Mission Control.
    static func make(windows: [ArrangementWindow], monitors: [CanvasMonitor], desks: DesksSnapshot, size: CGSize) -> ProfilePicture {
        let shown = monitors.filter { $0.presence != .inactive && $0.duplicateOf == nil }
        var picture = ProfilePicture(layout: StageLayout(monitors: shown, size: size))
        guard !shown.isEmpty, size.width > 0, size.height > 0 else { return ProfilePicture(layout: StageLayout(monitors: [], size: size)) }
        for device in picture.layout.devices {
            let own = windows.filter { $0.slot == device.id && !$0.isMinimized }
            let screen = desks.screen(for: device.id)
            let desktop = shownDesktop(own, open: screen?.current?.id, order: screen?.desktops.map(\.id) ?? [])
            let bounds = device.monitor.bounds
            var placed: [StageWindow] = []
            for window in own where window.desktopID == nil || window.desktopID == desktop {
                let global = window.isFullScreen ? bounds : CGRect(
                    x: bounds.minX + window.fraction.minX * bounds.width, y: bounds.minY + window.fraction.minY * bounds.height,
                    width: window.fraction.width * bounds.width, height: window.fraction.height * bounds.height)
                let rect = device.geometry.rect(global, in: bounds).intersection(device.geometry.screen)
                guard !rect.isNull, rect.width >= StageWindows.minimumSide, rect.height >= StageWindows.minimumSide else { continue }
                placed.append(StageWindow(
                    id: window.id, bundleID: window.bundleID, slot: device.id, rect: rect, isFullScreen: window.isFullScreen,
                    place: StagePlace(slot: device.id, frame: global)))
            }
            // Большие сзади, мелкие спереди (при равной площади — по порядку записей).
            let ordered = placed.enumerated().sorted { lhs, rhs in
                let left = lhs.element.rect.width * lhs.element.rect.height
                let right = rhs.element.rect.width * rhs.element.rect.height
                return left != right ? left > right : lhs.offset < rhs.offset
            }.map(\.element)
            picture.windows += StageWindows.withIcons(ordered, size: .picture)
        }
        return picture
    }

    /// Снимок макета, который летит в карточку: только экраны с картинкой — погасший корпус в снимке зажёгся бы. Оранжевых колец нет: всё, что
    /// запомнено, стоит на своих местах.
    static func snapshot(_ stage: StageLayout, windows: [StageWindow]) -> ProfilePicture {
        var layout = stage
        layout.devices = stage.devices.filter { $0.monitor.presence == .active && $0.monitor.duplicateOf == nil }
        return ProfilePicture(layout: layout, windows: StageWindows.calm(windows.filter { layout.device($0.slot) != nil }))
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

/// Картинка профиля: те же мониторы, обои и окна, что на макете, только мелко и без подписей.
struct ProfileThumbnail: View {
    let picture: ProfilePicture
    let icons: any AppIconProviding
    let wallpapers: any WallpaperProviding
    /// Начало имён рамок для тестов: «profile.<номер>» → «profile.<номер>.window.<окно>», «….icon.<окно>»; `nil` — не записывать.
    var frameID: String?
    /// Затемнение по местам экранов (проценты) — у снимка, который летит с макета; на самой карточке экраны яркие.
    var dimming: [String: Int] = [:]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(picture.layout.devices) { device in
                DeviceBack(device: device, wallpaper: wallpapers.wallpaper(for: device.monitor, dark: scheme == .dark))
            }
            ForEach(picture.windows) { window in
                MiniWindow(
                    window: window, icons: icons, frameID: frameID.map { "\($0).window.\(window.id)" },
                    iconFrameID: frameID.map { "\($0).icon.\(window.id)" })
                    .transition(.opacity)
            }
            ForEach(picture.layout.devices) { device in
                DeviceFront(device: device, dimming: dimming[device.id.rawValue] ?? 0)
            }
        }
        .frame(width: picture.layout.size.width, height: picture.layout.size.height, alignment: .topLeading)
        .motion(Motion.swap, value: Set(picture.windows.map(\.id)))
        .accessibilityHidden(true)
    }
}

// MARK: - Карточка профиля

struct ProfileCard: View {
    let model: AppModel
    let item: ArrangementInfo
    @State private var hovering = false

    /// Картинка шире, чем выше: мониторы стоят в ряд.
    static let pictureAspect: CGFloat = 2.25
    /// Поле картинки вокруг мониторов.
    static let picturePadding: CGFloat = 10

    var body: some View {
        let look = ProfileLook.make(
            item: item, canApply: model.canApplyArrangement, hint: model.applyArrangementHint, applying: model.applyingArrangement,
            activity: model.activity)
        if model.renamingArrangement == item.id {
            VStack(alignment: .leading, spacing: Self.titleGap) {
                ProfilePlate(selected: look.selected) { thumbnail(look) }
                editor
            }
            .registerFrame("profile.\(item.id)")
        } else {
            card(look)
        }
    }

    static let titleGap: CGFloat = 9

    // MARK: Обычный вид

    private func card(_ look: ProfileLook) -> some View {
        ZStack(alignment: .bottomTrailing) {
            Button {
                model.tapProfileCard(item.id)
            } label: {
                VStack(alignment: .leading, spacing: Self.titleGap) {
                    ProfilePlate(selected: look.selected, hovering: hovering && look.enabled) { thumbnail(look) }
                    ProfileCaption(title: item.name, detail: item.summary)
                        // Справа — место под «···»: имя не уходит под кнопку.
                        .padding(.trailing, ProfileMoreButton.side + 4)
                        .registerFrame("profile.\(item.id).title")
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(ProfileCardStyle())
            .disabled(!look.enabled)
            .help(look.help)
            .accessibilityLabel(look.accessibilityLabel)
            .accessibilityAddTraits(look.selected ? .isSelected : [])
            .registerFrame("profile.\(item.id)")
            ProfileMoreButton(model: model, item: item, open: model.profileMenu == item.id)
                .padding(.bottom, 3)
        }
        .opacity(look.dimmed && !look.busy ? 0.6 : 1)
        .onHover { hovering = $0 }
    }

    /// Стол профиля; пока с ним что-то делают — поверх «Включаю…».
    private func thumbnail(_ look: ProfileLook) -> some View {
        GeometryReader { proxy in
            let picture = ProfilePicture.make(
                windows: model.pictureWindows(item), monitors: model.canvas.monitors, desks: model.canvas.desks, size: proxy.size)
            ProfileThumbnail(picture: picture, icons: model.icons, wallpapers: model.wallpapers, frameID: "profile.\(item.id)")
                // Приглушается картинка целиком: иначе прозрачным становится каждый слой, и сквозь окна проступают обои.
                .compositingGroup()
                .flightEnd(item.id, picture)
        }
        .padding(Self.picturePadding)
        .overlay {
            if let title = look.busyTitle {
                BusyCapsule(title: title)
                    .registerFrame("profile.\(item.id).busy")
            }
        }
        .registerFrame("profile.\(item.id).picture")
    }

    // MARK: Поле имени

    /// «Переименовать…»: поле на месте имени, рядом ✓ и ✕. Return — сохранить, Esc — отмена; плохое имя — почему, под полем.
    private var editor: some View {
        let draft = Binding(get: { model.arrangementDraft }, set: { model.arrangementDraft = $0 })
        let problem = renameProblem
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                PanoTextField(text: draft, prompt: item.name, autoFocus: true, onSubmit: { model.commitRename() })
                    .accessibilityLabel("Новое имя профиля «\(item.name)»")
                    .registerFrame("profile.\(item.id).name")
                Button { model.commitRenameTapped() } label: {
                    Image(systemName: PanoIcon.confirm)
                        .font(.system(size: 17))
                        .foregroundStyle(problem == nil ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                }
                .buttonStyle(QuietIconButtonStyle(size: 24))
                .disabled(problem != nil)
                .help("Сохранить")
                .accessibilityLabel("Сохранить")
                .registerFrame("profile.\(item.id).saveName")
                Button { model.cancelRename() } label: {
                    Image(systemName: PanoIcon.close)
                        .font(.system(size: 17))
                }
                .buttonStyle(QuietIconButtonStyle(size: 24))
                // Esc в поле отменяет имя, а не закрывает правую панель.
                .keyboardShortcut(.cancelAction)
                .help("Отмена")
                .accessibilityLabel("Отмена")
                .registerFrame("profile.\(item.id).cancelName")
            }
            // Той же высоты, что имя с подписью: макет ниже не вздрагивает.
            .frame(minHeight: ProfileCaption.height)
            if let problem {
                Text(problem)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.orangeText)
                    .fixedSize(horizontal: false, vertical: true)
                    .registerFrame("profile.\(item.id).nameProblem")
            }
        }
    }

    /// Чем плохо набранное имя — пока набирают (пустое не ругаем: его скажет «Сохранить»).
    private var renameProblem: String? {
        let name = model.arrangementDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return AppModel.renameProblem(name, id: item.id, among: model.arrangements)
    }
}

/// Имя и строка под картинкой.
private struct ProfileCaption: View {
    let title: String
    let detail: String
    /// Нажать сейчас нельзя: название бледнее, а подпись под ним — причина — читается как обычно и занимает сколько нужно строк.
    var dimmed = false
    var detailFrameID: String?

    static let height: CGFloat = 32

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(dimmed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .truncationMode(.tail)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(dimmed ? 4 : 1)
                .fixedSize(horizontal: false, vertical: true)
                .modifier(OptionalFrame(id: detailFrameID))
        }
        .frame(minHeight: Self.height, alignment: .topLeading)
    }
}

/// Картинка карточки: мягкая ровная подложка. Кольцо выбранного профиля рисует ряд карточек (`profileRing`) — оно одно и переезжает.
private struct ProfilePlate<Content: View>: View {
    var selected = false
    var hovering = false
    @ViewBuilder let content: Content

    var body: some View {
        Color.clear
            .aspectRatio(ProfileCard.pictureAspect, contentMode: .fit)
            .overlay { content }
            .plate(cornerRadius: Metrics.pictureRadius, highlighted: hovering)
            .motion(Motion.hover, value: hovering)
            .anchorPreference(key: SelectedPlateKey.self, value: .bounds) { selected ? $0 : nil }
    }
}

/// Где подложка выбранного профиля.
private struct SelectedPlateKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

extension View {
    /// Кольцо цветом акцента вокруг картинки выбранного профиля, с зазором, как у выбранных обоев в «Системных настройках». Кольцо одно на
    /// весь ряд: сменился профиль — переезжает к его карточке.
    func profileRing(selected: String?) -> some View {
        overlayPreferenceValue(SelectedPlateKey.self) { anchor in
            GeometryReader { proxy in
                if let anchor {
                    ProfileRing(plate: proxy[anchor])
                }
            }
            .motion(Motion.glide, value: selected)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct ProfileRing: View {
    let plate: CGRect

    var body: some View {
        let width: CGFloat = 2.5
        let outset = 2 + width
        RoundedRectangle(cornerRadius: Metrics.pictureRadius + outset, style: .continuous)
            .strokeBorder(Color.accentColor, lineWidth: width)
            .frame(width: plate.width + outset * 2, height: plate.height + outset * 2)
            .registerFrame("profiles.ring")
            .position(x: plate.midX, y: plate.midY)
    }
}

/// «···» на карточке: меню профиля (`ProfileMenu`). Видно и без наведения; открытое меню — цветом акцента.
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
                .font(.system(size: 13, weight: .bold))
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
            : AnyShapeStyle(Color.primary.opacity(configuration.isPressed ? 0.16 : (hovering ? 0.10 : 0)))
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

/// Карточка при нажатии чуть уходит вглубь.
private struct ProfileCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .motion(Motion.press, value: configuration.isPressed)
    }
}

// MARK: - «Новый профиль»

/// Последняя карточка ряда: «+», «Новый профиль» и «как всё стоит сейчас». Нажатие — поле имени прямо в карточке и «Создать» (Return тоже
/// создаёт, Esc — отмена); пустое имя — по порядку («Третий»: оно и стоит в пустом поле серым). Следующий шаг — здесь
/// (`newProfileIsNextStep`), «+» — цветом акцента. Нельзя сейчас (второй вход не решён, нет доступа к окнам) — «+» и название бледные, а почему
/// — подпись карточки.
struct NewProfileCard: View {
    let model: AppModel
    @State private var hovering = false

    static let title = "Новый профиль"
    static let caption = "как всё стоит сейчас"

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
                face(caption: caption, busy: false, dimmed: false)
            }
            .buttonStyle(ProfileCardStyle())
            .onHover { hovering = $0 }
            .help("Запомнить, как стоят мониторы и окна, новым профилем")
            .accessibilityLabel("\(Self.title): \(Self.caption)")
            .registerFrame("profiles.new")
        } else {
            face(caption: caption, busy: busy, dimmed: hint != nil)
                .help(hint ?? caption)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(busy ? Activity.savingArrangement.title : "\(Self.title) — сейчас нельзя: \(caption)")
                .registerFrame("profiles.new")
        }
    }

    private func face(caption: String, busy: Bool, dimmed: Bool) -> some View {
        VStack(alignment: .leading, spacing: ProfileCard.titleGap) {
            ProfilePlate(hovering: hovering && !dimmed && !busy) {
                Image(systemName: busy ? PanoIcon.busy : "plus")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(model.newProfileIsNextStep ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                    .opacity(dimmed ? 0.45 : 1)
            }
            ProfileCaption(title: Self.title, detail: caption, dimmed: dimmed, detailFrameID: "profiles.new.caption")
        }
        .contentShape(Rectangle())
    }

    private var editor: some View {
        let draft = Binding(get: { model.newProfileDraft }, set: { model.newProfileDraft = $0 })
        let problem = model.newProfileNameProblem(model.newProfileDraft)
        return VStack(alignment: .leading, spacing: ProfileCard.titleGap) {
            ProfilePlate {
                VStack(spacing: 8) {
                    PanoTextField(text: draft, prompt: model.nextArrangementName(), autoFocus: true, onSubmit: { model.commitNewProfile() })
                        .accessibilityLabel("Имя нового профиля")
                        .registerFrame("profiles.new.name")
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
                    .fixedSize()
                }
                .padding(.horizontal, 10)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.title)
                    .font(.system(size: 13, weight: .semibold))
                Text(problem ?? Self.caption)
                    .font(.system(size: 11))
                    .foregroundStyle(problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Palette.orangeText))
                    .fixedSize(horizontal: false, vertical: true)
                    .modifier(RegisterWhen(active: problem != nil, id: "profiles.new.problem"))
            }
            .frame(minHeight: ProfileCaption.height, alignment: .topLeading)
        }
        .registerFrame("profiles.new")
    }
}

// MARK: - Сетка карточек

/// Карточки профилей рядом с переносом: колонок столько, сколько влезает карточек не уже `minWidth`; карточка не шире `maxWidth` (одна
/// карточка не растягивается на весь блок, а новая карточка не меняет ширину прежних); высота ряда — по самой высокой карточке, все
/// карточки ряда — одной высоты. В самом узком окне — четыре в ряд, в окне обычного размера четыре карточки стоят ровно над четырьмя
/// модулями мониторов (зазор тот же).
struct ProfileGrid: Layout {
    var minWidth: CGFloat = 140
    var maxWidth: CGFloat = 260
    var spacing: CGFloat = 12
    var rowSpacing: CGFloat = 14

    func columns(for width: CGFloat) -> Int {
        guard width.isFinite else { return 2 }
        return max(1, Int((width + spacing) / (minWidth + spacing)))
    }

    /// Колонок — по ширине, но не больше, чем карточек: четыре карточки в широком окне не ужимаются под пустые места.
    func cellWidth(for width: CGFloat, count: Int) -> CGFloat {
        guard width.isFinite else { return maxWidth }
        let columns = CGFloat(min(columns(for: width), max(count, 1)))
        return max(min(minWidth, width), min(maxWidth, (width - spacing * (columns - 1)) / columns))
    }

    private func rows(_ count: Int, columns: Int) -> [Range<Int>] {
        stride(from: 0, to: count, by: columns).map { $0..<min($0 + columns, count) }
    }

    private func heights(_ subviews: Subviews, rows: [Range<Int>], cell: CGFloat) -> [CGFloat] {
        rows.map { row in subviews[row].map { $0.sizeThatFits(ProposedViewSize(width: cell, height: nil)).height }.max() ?? 0 }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? (maxWidth * 2 + spacing)
        let rows = rows(subviews.count, columns: columns(for: width))
        let heights = heights(subviews, rows: rows, cell: cellWidth(for: width, count: subviews.count))
        return CGSize(width: width, height: heights.reduce(0, +) + rowSpacing * CGFloat(max(heights.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let cell = cellWidth(for: bounds.width, count: subviews.count)
        let rows = rows(subviews.count, columns: columns(for: bounds.width))
        var y = bounds.minY
        for (row, height) in zip(rows, heights(subviews, rows: rows, cell: cell)) {
            for (column, index) in row.enumerated() {
                subviews[index].place(
                    at: CGPoint(x: bounds.minX + CGFloat(column) * (cell + spacing), y: y),
                    proposal: ProposedViewSize(width: cell, height: height))
            }
            y += height + rowSpacing
        }
    }
}
