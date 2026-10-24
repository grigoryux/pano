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

    /// Экраны на холсте: подключённые, выключенные (закрытая крышка) и «призраки» — экраны профиля, которых сейчас нет.
    /// Окна на холст добавляет слой окон.
    static func canvas(snapshot: DisplaySnapshot, document: LayoutDocument, waitingSince: Date?) -> MonitorsCanvasModel {
        let candidates = ProfileMatcher.candidates(snapshot: snapshot, document: document)
        // Для призраков берём профиль, которого ждём (он больше подходящего), иначе подходящий.
        let profile = candidates.partial?.profile ?? candidates.complete
        let slots = slotsByDisplay(snapshot: snapshot, document: document)

        var monitors: [CanvasMonitor] = []
        for display in snapshot.displays {
            guard let slot = slots[display.runtimeID] else { continue }
            if display.isActive {
                monitors.append(CanvasMonitor(
                    slot: slot, name: label(for: display), bounds: display.bounds, presence: .active, isBuiltIn: display.evidence.isBuiltin,
                    nameless: !display.evidence.isBuiltin && display.evidence.name.isEmpty))
            } else if let layout = savedLayout(for: slot, in: document) {
                // Выключенный экран система рисует где попало; ставим его туда, где он стоит в сохранённой раскладке.
                monitors.append(CanvasMonitor(
                    slot: slot, name: label(for: display), bounds: frame(of: layout), presence: .inactive, isBuiltIn: display.evidence.isBuiltin))
            }
        }
        if let profile {
            let present = Set(DisplaySetFingerprint.tokens(for: snapshot.displays))
            let shown = Set(monitors.map(\.slot))
            // Выключенный экран (закрытая крышка) уже нарисован как выключенный: второго, пунктирного, не нужно.
            for layout in profile.layouts where !present.contains(layout.token) && !shown.contains(layout.slot) {
                // Экран из профиля, которого сейчас нет: пунктиром на сохранённом месте; «ждём» — только пока набор собирается.
                monitors.append(CanvasMonitor(
                    slot: layout.slot, name: label(for: layout), bounds: frame(of: layout), presence: .ghost(waitingSince: waitingSince),
                    isBuiltIn: layout.slot == "ноутбук"))
            }
        }
        monitors.sort { ($0.bounds.minX, $0.bounds.minY, $0.slot) < ($1.bounds.minX, $1.bounds.minY, $1.slot) }
        return MonitorsCanvasModel(monitors: monitors, ghosts: [])
    }

    /// Места экранов, как их видит окно на холсте: назначенные владельцем, а экранам без места (незнакомый монитор, телевизор, набор
    /// без сохранённой раскладки) — предложенные по имени, не занимая чужих. Ключ — номер экрана системы.
    static func slotsByDisplay(snapshot: DisplaySnapshot, document: LayoutDocument) -> [UInt32: SlotID] {
        var resolved: [UInt32: SlotID] = [:]
        for resolution in IdentityResolver.resolve(displays: snapshot.active, assignments: document.assignments, overrides: document.overrides) {
            if let slot = resolution.slot { resolved[resolution.runtimeID] = slot }
        }
        for display in snapshot.displays where !display.isActive {
            let single = IdentityResolver.resolve(displays: [display], assignments: document.assignments, overrides: document.overrides)
            if let slot = single.first?.slot { resolved[display.runtimeID] = slot }
        }
        let unresolved = snapshot.displays.filter { resolved[$0.runtimeID] == nil }
        let proposals = SlotNamer.proposals(for: unresolved, taken: Set(document.assignments.map(\.slot)).union(resolved.values))
        return resolved.merging(proposals) { assigned, _ in assigned }
    }

    /// Места ПОДКЛЮЧЁННЫХ (активных) экранов с границами — те же, что на холсте: по ним слой окон показывает рабочие столы, пока набор
    /// экранов не подтверждён.
    static func activeSlots(snapshot: DisplaySnapshot, document: LayoutDocument) -> [SlotID: DisplayGeometry] {
        let slots = slotsByDisplay(snapshot: snapshot, document: document)
        var result: [SlotID: DisplayGeometry] = [:]
        for display in snapshot.active {
            guard let slot = slots[display.runtimeID], result[slot] == nil else { continue }
            result[slot] = DisplayGeometry(runtimeID: display.runtimeID, bounds: display.bounds)
        }
        return result
    }

    // MARK: Разница

    /// «Что изменится»: что сдвинет и переключит «Вернуть». `nil` — сравнивать не с чем.
    static func diff(snapshot: DisplaySnapshot, document: LayoutDocument) -> LayoutDiff? {
        let candidates = ProfileMatcher.candidates(snapshot: snapshot, document: document)
        guard let profile = candidates.complete ?? candidates.partial?.profile else { return nil }
        let diff = DisplayDiff.compare(snapshot: snapshot, profile: profile)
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
        let way = persistence(snapshot: snapshot, profile: profile, document: document)
        return LayoutDiff(changes: changes, persistence: way.persistence, sessionReasons: way.reasons)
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
        switch ApplyPlanner.plan(
            snapshot: snapshot, profile: profile, assignments: document.assignments, overrides: document.overrides, allowPartial: true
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
        let present = Set(snapshot.map { DisplaySetFingerprint.tokens(for: $0.displays) } ?? [])
        let rows = document.profiles.map { profile in
            DisplayProfileSummary(
                id: profile.fingerprint,
                screens: profile.layouts.map { .init(slot: $0.slot, name: label(for: $0)) },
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

    /// Где место стоит в самой свежей раскладке, в которой оно есть (выключенному экрану своей раскладки может и не быть).
    private static func savedLayout(for slot: SlotID, in document: LayoutDocument) -> SlotLayout? {
        document.profiles
            .sorted { $0.savedAt > $1.savedAt }
            .lazy.compactMap { profile in profile.layouts.first { $0.slot == slot } }
            .first
    }

    private static func frame(of layout: SlotLayout) -> CGRect {
        CGRect(origin: layout.origin, size: CGSize(width: layout.mode.width, height: layout.mode.height))
    }
}
