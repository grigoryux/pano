import CoreGraphics
import Foundation
import MonitorCore
import MonitorDisplays
import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Перевод внутренних значений слоя экранов в значения для окна (`MonitorFeatures/Ports/PortValues.swift`). Чистые
// функции: ни системы, ни часов — всё проверяется на заданных наборах экранов.
// ═══════════════════════════════════════════════════════════════════════════════

enum DisplayMapping {
    /// Подпись встроенного экрана. По подписи слой затемнения находит экран (`ScreenDimmer.label`): менять — в обоих местах.
    static let builtInLabel = "Экран ноутбука"
    /// Подпись монитора, имя которого система не прислала (у `ScreenDimmer.label` — такая же).
    static let unnamedLabel = "Монитор"

    // MARK: Состояние

    /// Состояние слоя для окна. `previous` нужен, чтобы «ждём с такого-то момента» не прыгало при повторных сообщениях слоя.
    static func status(_ status: DisplayLayerStatus, previous: DisplayStatus?, now: Date, lastApplyChanged: Int) -> DisplayStatus {
        switch status {
        case .idle, .alreadyCorrect, .suspended:
            return .idle
        case .shadow(let wouldChange):
            // Автовосстановление выключено, экраны стоят не так, как сохранено: окно показывает это с призывом «Применить сейчас».
            return .differs(changes: wouldChange)
        case .assembling(let have, let want, let since):
            // «Ждём экраны 4 из 4» бессмысленно: все на месте, слой ждёт лишь тишины. Для окна это «экраны меняются».
            if have >= want {
                if case .settling(let started)? = previous { return .settling(since: started) }
                return .settling(since: since)
            }
            return .assembling(have: have, want: want, since: since)
        case .settling:
            if case .settling(let since)? = previous { return .settling(since: since) }
            return .settling(since: now)
        case .applying:
            // Запись одной транзакцией: «сколько из скольких» не бывает, показываем число экранов, которые сдвигаются.
            return .applying(done: 0, total: max(1, lastApplyChanged))
        case .applied:
            // Момент подтверждения не ползёт вперёд, когда окно просит перечитать то же состояние (после «Сохранить», «Удалить»).
            if case .applied(let at)? = previous { return .applied(at: at) }
            return .applied(at: now)
        case .noProfile:
            return .noProfile
        case .partial(let have, let want):
            // Недостающий экран не пришёл за срок. Слой слушает дальше, но «ждём N с» бесконечно — неправда, и кнопка «Сохранить»
            // обязана работать (набор с закрытой крышкой или без одной панели — тоже набор): окно видит «набор неполный».
            return .incomplete(have: have, want: want)
        case .failed(let failure):
            return .degraded(reason: DisplayTexts.reason(failure))
        }
    }

    /// Снимок слоя для окна: статус плюс то, что нужно кнопкам (есть ли раскладка набора, полон ли набор).
    ///
    /// «Набор полон» — слово слоя, а не сверка с самым большим профилем: пока слой ждёт недостающий экран или сдался («набор неполный»),
    /// набор неполон; а когда слой принял раскладку именно для этих экранов (владелец сохранил её для набора без одной панели или
    /// с закрытой крышкой), он полон, хотя профиль побольше ещё хранится.
    static func layerState(status: DisplayStatus, snapshot: DisplaySnapshot?, document: LayoutDocument) -> DisplayLayerState {
        let complete: Bool
        switch status {
        case .incomplete: complete = false
        case .assembling(let have, let want, _): complete = have >= want
        default: complete = true
        }
        guard let snapshot else { return DisplayLayerState(status: status, hasProfile: false, setIsComplete: complete) }
        let candidates = ProfileMatcher.candidates(snapshot: snapshot, document: document)
        return DisplayLayerState(status: status, hasProfile: candidates.complete != nil, setIsComplete: complete)
    }

    // MARK: Холст

    /// Экраны на холсте: подключённые, выключенные (закрытая крышка) и «призраки» — экраны профиля, которых сейчас нет. Видеоповтор не
    /// рисуется: своего места на рабочем столе у него нет (и призраком тоже — он подключён). Окна на холст добавляет слой окон.
    ///
    /// Выключенные и призраки стоят по сохранённой раскладке, но не поверх подключённых: раскладка сдвигается так, как сдвинулись общие
    /// с ней подключённые мониторы, а место, всё равно легшее на плитку, выталкивается рядом (`AbsentMonitorLayout`). Рамка холста —
    /// по расставленным местам.
    ///
    /// Второй вход монитора (`DuplicateSuspicion`): у его плитки — место оригинала (`duplicateOf`), а если владелец уже решил «прятать»,
    /// а macOS снова его показала, — `duplicateHideRemembered`. Решение «это другой монитор» снимает пометку. Спрятанный второй вход не
    /// рисуется, у оригинала — `hiddenDuplicate` («Показать» в «Настройках»).
    /// - Parameter connections: как подключён каждый экран (`DisplayConnections.classify`): по ним одноимённые мониторы делят места и по
    ///   ним же узнаётся второй вход (без сведений — пометок нет).
    static func canvas(
        snapshot: DisplaySnapshot, document: LayoutDocument, waitingSince: Date?, connections: [UInt32: DisplayConnection] = [:]
    ) -> MonitorsCanvasModel {
        let candidates = ProfileMatcher.candidates(snapshot: snapshot, document: document)
        // Для призраков берём профиль, которого ждём (он больше подходящего), иначе подходящий.
        let profile = candidates.partial?.profile ?? candidates.complete
        let slots = slotsByDisplay(snapshot: snapshot, document: document, connections: connections)

        var monitors: [CanvasMonitor] = []
        // Нарисованные по сохранённой раскладке (выключенные и призраки): номер плитки и раскладка, откуда её место.
        var away: [(index: Int, source: DisplayProfile)] = []
        for display in snapshot.displays where display.mirrorOf == nil {
            guard let slot = slots[display.runtimeID] else { continue }
            if display.isActive {
                monitors.append(CanvasMonitor(
                    slot: slot, name: label(for: display), bounds: display.bounds, presence: .active, isBuiltIn: display.evidence.isBuiltin,
                    nameless: !display.evidence.isBuiltin && display.evidence.name.isEmpty))
            } else if let saved = savedLayout(for: slot, in: document) {
                // Выключенный экран система рисует где попало; ставим его туда, где он стоит в сохранённой раскладке.
                away.append((monitors.count, saved.profile))
                monitors.append(CanvasMonitor(
                    slot: slot, name: label(for: display), bounds: frame(of: saved.layout), presence: .inactive,
                    isBuiltIn: display.evidence.isBuiltin))
            }
        }
        if let profile {
            let excluded = DuplicateHides.excludedKeys(in: snapshot, decisions: document.duplicates)
            let present = Set(DisplaySetFingerprint.tokens(for: snapshot.displays, excluding: excluded))
            let shown = Set(monitors.map(\.slot))
            // Подключён, но не на рабочем столе (видеоповтор, закрытая крышка): не «нет на месте» — призраком не рисуется.
            let switchedOff = ProfileMatcher.switchedOffMembers(of: profile, in: snapshot)
            // Выключенный экран (закрытая крышка) уже нарисован как выключенный: второго, отсутствующего, не нужно.
            for layout in profile.layouts
            where !present.contains(layout.token) && !shown.contains(layout.slot) && !switchedOff.contains(layout.token) {
                // Экран из профиля, которого сейчас нет: погасшим корпусом по сохранённой раскладке; «ждём» — только пока набор собирается.
                away.append((monitors.count, profile))
                monitors.append(CanvasMonitor(
                    slot: layout.slot, name: label(for: layout), bounds: frame(of: layout), presence: .ghost(waitingSince: waitingSince),
                    isBuiltIn: layout.slot == "ноутбук"))
            }
        }
        markDuplicates(&monitors, snapshot: snapshot, document: document, slots: slots, connections: connections)
        placeAway(&monitors, away: away, snapshot: snapshot, ghostsProfile: profile)
        monitors.sort { ($0.bounds.minX, $0.bounds.minY, $0.slot) < ($1.bounds.minX, $1.bounds.minY, $1.slot) }
        return MonitorsCanvasModel(monitors: monitors, ghosts: [])
    }

    /// Выключенные и призраки — рядом с подключёнными, а не поверх них (`AbsentMonitorLayout`). Сдвиг — по общим подключённым мониторам
    /// ТОЙ раскладки, откуда взято место: у призраков это профиль набора, а выключенный экран берёт место из самой свежей раскладки, где он
    /// есть, — у неё может быть своя система координат (другой главный экран). Первой расставляется раскладка призраков, затем остальные
    /// от свежей к старой; уже расставленные места — препятствия для следующих.
    private static func placeAway(
        _ monitors: inout [CanvasMonitor], away: [(index: Int, source: DisplayProfile)], snapshot: DisplaySnapshot,
        ghostsProfile: DisplayProfile?
    ) {
        guard !away.isEmpty else { return }
        var sources: [DisplayProfile] = []
        for entry in away where !sources.contains(where: { $0.id == entry.source.id }) { sources.append(entry.source) }
        sources.sort { left, right in
            if (left.id == ghostsProfile?.id) != (right.id == ghostsProfile?.id) { return left.id == ghostsProfile?.id }
            if left.savedAt != right.savedAt { return left.savedAt > right.savedAt }
            return left.id.uuidString < right.id.uuidString
        }
        var obstacles = monitors.filter { $0.presence == .active }.map(\.bounds)
        for source in sources {
            let entries = away.filter { $0.source.id == source.id }
            // Общие мониторы — экраны этой раскладки, которые сейчас на рабочем столе (`bind` берёт только их).
            let anchors = ProfileMatcher.bind(snapshot: snapshot, profile: source).compactMap { binding in
                binding.display.map { (saved: frame(of: binding.layout), live: $0.bounds) }
            }
            let placed = AbsentMonitorLayout.place(
                entries.map { (id: monitors[$0.index].slot, saved: monitors[$0.index].bounds) }, live: obstacles, anchors: anchors)
            for entry in entries {
                guard let rect = placed[monitors[entry.index].slot] else { continue }
                monitors[entry.index].bounds = rect
                obstacles.append(rect)
            }
        }
    }

    /// Пометки второго входа на плитках (см. `canvas`).
    private static func markDuplicates(
        _ monitors: inout [CanvasMonitor], snapshot: DisplaySnapshot, document: LayoutDocument, slots: [UInt32: SlotID],
        connections: [UInt32: DisplayConnection]
    ) {
        func tile(_ display: ObservedDisplay) -> Int? {
            guard let slot = slots[display.runtimeID] else { return nil }
            return monitors.firstIndex { $0.slot == slot && $0.presence == .active }
        }
        for suspect in DuplicateSuspicion.suspects(in: snapshot, connections: connections, decisions: document.duplicates)
        where suspect.decision?.hide != false {
            guard let index = tile(suspect.duplicate), let original = slots[suspect.original.runtimeID] else { continue }
            monitors[index].duplicateOf = original
            monitors[index].duplicateHideRemembered = suspect.decision?.hide == true
        }
        for decision in document.duplicates where decision.hide && DuplicateHides.isHidden(decision, in: snapshot) {
            guard let original = snapshot.active.first(where: { $0.key == decision.original }), let index = tile(original) else { continue }
            monitors[index].hiddenDuplicate = true
        }
    }

    /// Места экранов, как их видит окно на холсте: назначенные владельцем, а экранам без места (незнакомый монитор, телевизор, набор
    /// без сохранённой раскладки) — предложенные по имени, не занимая мест подключённых экранов; монитор с тем же именем, что у
    /// запомненного, получает его место (`SlotNamer`), так же, как при «Запомнить». Видеоповтор места не получает. Ключ — номер экрана
    /// системы.
    static func slotsByDisplay(
        snapshot: DisplaySnapshot, document: LayoutDocument, connections: [UInt32: DisplayConnection] = [:]
    ) -> [UInt32: SlotID] {
        var resolved: [UInt32: SlotID] = [:]
        for resolution in IdentityResolver.resolve(displays: snapshot.active, assignments: document.assignments, overrides: document.overrides) {
            if let slot = resolution.slot { resolved[resolution.runtimeID] = slot }
        }
        // Выключенные (закрытая крышка, сон) опознаются вместе, а занятое место второй раз не раздаётся: поодиночке два одинаковых монитора
        // (или два входа одного) уснули бы под одним местом, и на макете стояли бы два монитора с одним и тем же номером.
        let off = snapshot.displays.filter { !$0.isActive && $0.mirrorOf == nil }
        var taken = Set(resolved.values)
        for resolution in IdentityResolver.resolve(displays: off, assignments: document.assignments, overrides: document.overrides) {
            if let slot = resolution.slot, taken.insert(slot).inserted { resolved[resolution.runtimeID] = slot }
        }
        let unresolved = snapshot.displays.filter { resolved[$0.runtimeID] == nil && $0.mirrorOf == nil }
        let proposals = SlotNamer.proposals(
            for: unresolved, taken: Set(resolved.values), registry: document.assignments, connections: connections)
        return resolved.merging(proposals) { assigned, _ in assigned }
    }

    /// Места ПОДКЛЮЧЁННЫХ (активных) экранов с границами — те же, что на холсте: по ним слой окон показывает рабочие столы, пока набор
    /// экранов не подтверждён.
    static func activeSlots(
        snapshot: DisplaySnapshot, document: LayoutDocument, connections: [UInt32: DisplayConnection] = [:]
    ) -> [SlotID: DisplayGeometry] {
        let slots = slotsByDisplay(snapshot: snapshot, document: document, connections: connections)
        var result: [SlotID: DisplayGeometry] = [:]
        for display in snapshot.active {
            guard let slot = slots[display.runtimeID], result[slot] == nil else { continue }
            result[slot] = DisplayGeometry(runtimeID: display.runtimeID, bounds: display.bounds)
        }
        return result
    }

    // MARK: Разница

    /// «Что изменится»: что сдвинет, переключит и спрячет «Вернуть». `nil` — сравнивать не с чем.
    static func diff(snapshot: DisplaySnapshot, document: LayoutDocument) -> LayoutDiff? {
        let candidates = ProfileMatcher.candidates(snapshot: snapshot, document: document)
        guard let profile = candidates.complete ?? candidates.partial?.profile else { return nil }
        let hides = pendingHides(snapshot: snapshot, document: document)
        let diff = DisplayDiff.compare(snapshot: snapshot, profile: profile, hides: hides)
        let bindings = ProfileMatcher.bind(snapshot: snapshot, profile: profile)
        var changes: [LayoutDiff.Change] = []
        for entry in diff.entries {
            guard let binding = bindings.first(where: { $0.layout.slot == entry.slot }), let display = binding.display else { continue }
            let name = label(for: binding.layout)
            if let delta = entry.originDelta {
                let from = display.bounds.origin
                changes.append(.init(
                    slot: entry.slot, name: name,
                    kind: .move(from: from, to: CGPoint(x: from.x + delta.dx, y: from.y + delta.dy))))
            }
            if let change = entry.modeChange {
                changes.append(.init(
                    slot: entry.slot, name: name,
                    kind: .resize(
                        from: CGSize(width: change.from.width, height: change.from.height),
                        to: CGSize(width: change.to.width, height: change.to.height))))
            }
        }
        for slot in diff.missing {
            guard let layout = profile.layouts.first(where: { $0.slot == slot }) else { continue }
            changes.append(.init(slot: slot, name: label(for: layout), kind: .missing))
        }
        // Второй вход снова виден, а владелец решил его прятать: строка — по месту и имени оригинала.
        for hide in diff.hides {
            guard let master = snapshot.active.first(where: { $0.runtimeID == hide.masterID }) else { continue }
            let slot = bindings.first { $0.display?.runtimeID == master.runtimeID }?.layout.slot ?? hide.masterSlot ?? SlotID(label(for: master))
            changes.append(.init(slot: slot, name: label(for: master), kind: .hide))
        }
        let way = persistence(snapshot: snapshot, profile: profile, document: document)
        return LayoutDiff(changes: changes, persistence: way.persistence, sessionReasons: way.reasons)
    }

    /// Что спрятать по решениям владельца (второй вход снова виден) — то же, что возьмёт слой при «Вернуть».
    static func pendingHides(snapshot: DisplaySnapshot, document: LayoutDocument) -> [MirrorStep] {
        DuplicateHides.pending(
            snapshot: snapshot, decisions: document.duplicates, assignments: document.assignments, overrides: document.overrides)
    }

    /// Как запишется положение мониторов — по плану применения (тот же планировщик, что исполнит запись): насовсем только для полного
    /// набора с однозначным опознанием и без лишних мониторов, которые пришлось бы отодвинуть. Когда для плана нужны режимы мониторов
    /// (их у чистой функции нет), способ не называем: его выберет слой при записи.
    ///
    /// «Только до выхода из системы» — с причинами по именам: кого из набора нет, какие лишние мониторы план отодвигает, опознаны ли
    /// мониторы набора уверенно (те же условия, что у планировщика). Не подошло ни одно — причин нет, окно скажет общими словами.
    static func persistence(
        snapshot: DisplaySnapshot, profile: DisplayProfile, document: LayoutDocument
    ) -> (persistence: LayoutDiff.Persistence?, reasons: [LayoutDiff.SessionReason]) {
        // Второй вход, который «Вернуть» спрячет, не «лишний монитор на пути»: план его не отодвигает.
        switch ApplyPlanner.plan(
            snapshot: snapshot, profile: profile, assignments: document.assignments, overrides: document.overrides, allowPartial: true,
            hides: pendingHides(snapshot: snapshot, document: document)
        ) {
        case .success(let plan):
            if plan.option == .permanently && plan.isComplete { return (.permanent, []) }
            let bindings = ProfileMatcher.bind(snapshot: snapshot, profile: profile)
            var reasons: [LayoutDiff.SessionReason] = []
            let missing = bindings.filter { $0.display == nil }.map { label(for: $0.layout) }
            if !missing.isEmpty { reasons.append(.missing(missing)) }
            let extra = plan.parkedExtras.compactMap { id in snapshot.displays.first { $0.runtimeID == id }.map { label(for: $0) } }
            if !extra.isEmpty { reasons.append(.extra(extra)) }
            let resolutions = IdentityResolver.resolve(snapshot: snapshot, assignments: document.assignments, overrides: document.overrides)
            let uncertain = bindings.compactMap(\.display).contains { display in
                resolutions.first { $0.runtimeID == display.runtimeID }?.confidence != .high
            }
            if uncertain { reasons.append(.uncertain) }
            return (.session, reasons)
        case .failure:
            return (nil, [])
        }
    }

    // MARK: Подключение

    /// Подключение для окна. Через драйвер — «DisplayLink», только если работает DisplayLink Manager (экраны DisplayLink без него не
    /// появляются): иначе это другой драйвер или экран по сети (AirPlay, Sidecar).
    static func link(_ connection: DisplayConnection, driver: DriverStatus) -> MonitorLink {
        switch connection {
        case .direct: .direct
        case .driver: driver.running ? .displayLink : .otherDriver
        case .unknown: .unknown
        }
    }

    // MARK: Разрешение

    /// Вариант разрешения для окна. «По умолчанию» — флаг системы kDisplayModeDefaultFlag: замер 21.10.2026 — у панелей TriFold это
    /// чёткий 1280×800, у встроенного — чёткий 1728×1117. Пиксели панели без растяжения (2560×1600 у панелей, 3456×2234 у встроенного) —
    /// другой вариант, отдельной пометки у него нет.
    static func option(_ choice: ModeChoice) -> DisplayModeOption {
        DisplayModeOption(
            id: choice.id, width: choice.spec.width, height: choice.spec.height, isHiDPI: choice.spec.isHiDPI,
            hz: choice.spec.hz > 0 ? choice.spec.hz : nil, isCurrent: choice.isCurrent, isDefault: choice.isDefault)
    }

    // MARK: Профили

    static func summaries(snapshot: DisplaySnapshot?, document: LayoutDocument) -> [DisplayProfileSummary] {
        let present = Set(snapshot.map {
            DisplaySetFingerprint.tokens(for: $0.displays, excluding: DuplicateHides.excludedKeys(in: $0, decisions: document.duplicates))
        } ?? [])
        // У каждого монитора набора — где он стоит и какого он размера, как запомнено: по ним «Запомненные мониторы» в «Настройках»
        // ставят мониторы слева направо и отличают одноимённые наборы по разрешениям.
        let rows = document.profiles.map { profile in
            DisplayProfileSummary(
                id: profile.fingerprint,
                screens: profile.layouts.map {
                    .init(slot: $0.slot, name: label(for: $0), frame: frame(of: $0), isBuiltIn: $0.slot == "ноутбук")
                },
                savedAt: profile.savedAt,
                isCurrent: Set(profile.requiredTokens).isSubset(of: present))
        }
        // Подходящий набору сейчас — первым, остальные от свежих к старым.
        return rows.sorted { left, right in
            if left.isCurrent != right.isCurrent { return left.isCurrent }
            return (left.savedAt ?? .distantPast) > (right.savedAt ?? .distantPast)
        }
    }

    // MARK: Подписи

    static func label(for display: ObservedDisplay) -> String {
        if display.evidence.isBuiltin { return builtInLabel }
        return display.evidence.name.isEmpty ? unnamedLabel : display.evidence.name
    }

    static func label(for layout: SlotLayout) -> String {
        if !layout.key.name.isEmpty { return layout.key.name }
        return layout.slot == "ноутбук" ? builtInLabel : layout.slot.rawValue
    }

    /// Где место стоит в самой свежей раскладке, в которой оно есть (выключенному экрану своей раскладки может и не быть), и сама эта
    /// раскладка: по её общим подключённым мониторам место сдвигается на холсте (`placeAway`).
    private static func savedLayout(for slot: SlotID, in document: LayoutDocument) -> (layout: SlotLayout, profile: DisplayProfile)? {
        document.profiles
            .sorted { $0.savedAt > $1.savedAt }
            .lazy.compactMap { profile in profile.layouts.first { $0.slot == slot }.map { (layout: $0, profile: profile) } }
            .first
    }

    private static func frame(of layout: SlotLayout) -> CGRect {
        CGRect(origin: layout.origin, size: CGSize(width: layout.mode.width, height: layout.mode.height))
    }
}
