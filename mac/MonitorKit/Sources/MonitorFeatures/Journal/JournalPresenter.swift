import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Журнал для человека: строка JSONL → «что случилось». Виды событий описаны в `MonitorCore/EventLog.swift`
// (display.*, power.*, coordinator.*, apply.*, write_check.*, layout.*, window.*); поля у слоёв свои, поэтому неизвестное
// не прячется, а показывается как есть (вид события и поля по порядку).
//
// Слои пишут в журнал короткие метки (`failure: "cg"`, `outcome: "works"`), а не описания значений Swift: перевод на русский — здесь,
// по таблицам ниже. Договор проверяют `JournalContractTests` (все виды событий из исходников слоёв имеют фразу) и сквозные
// сценарии (никаких `cg(step: …)` в значениях).
//
// ⛔ В журнале нет имён приложений и заголовков окон — и здесь их не появляется: только числа, флаги и короткие метки.
// ═══════════════════════════════════════════════════════════════════════════════

public struct JournalEntry: Sendable, Equatable, Identifiable {
    /// Номер строки в прочитанном куске журнала (по нему порядок).
    public var id: Int
    public var time: Date
    public var text: String
    /// Подробности: поля события по-русски («есть 3 · нужно 4»).
    public var detail: String?
    public var symbol: String
    public var tone: StatusTone

    public init(id: Int, time: Date, text: String, detail: String?, symbol: String, tone: StatusTone) {
        self.id = id
        self.time = time
        self.text = text
        self.detail = detail
        self.symbol = symbol
        self.tone = tone
    }
}

public enum JournalPresenter {
    /// Записи для списка: новые сверху. Номер строки зависит от самого события, а не от места в прочитанном куске: когда журнал длиннее
    /// окна и старые события уходят, остальные строки сохраняют свои номера (иначе вид перерисовывал бы весь список на каждом опросе).
    public static func entries(from events: [LogEvent]) -> [JournalEntry] {
        var seen: [String: Int] = [:]
        var result: [JournalEntry] = []
        result.reserveCapacity(events.count)
        for event in events {
            let fields = event.fields.keys.sorted().map { "\($0)=\(event.fields[$0].map { String(describing: $0) } ?? "")" }.joined(separator: ",")
            let base = "\(Int((event.time.timeIntervalSince1970 * 1000).rounded()))|\(event.kind)|\(fields)"
            let occurrence = seen[base, default: 0]
            seen[base] = occurrence + 1
            result.append(entry(event, id: stableID("\(base)|\(occurrence)")))
        }
        return result.reversed()
    }

    /// Устойчивый номер по ключу (FNV-1a): один и тот же в каждом запуске, чтобы вид и тесты не зависели от порядка в выборке.
    private static func stableID(_ key: String) -> Int {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in key.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return Int(truncatingIfNeeded: hash & 0x7fff_ffff_ffff_ffff)
    }

    /// Есть ли у вида события своя фраза (проверка договора со слоями: незнакомое читалось бы сырым).
    static func hasPhrase(_ kind: String) -> Bool { phrases[kind] != nil }

    public static func entry(_ event: LogEvent, id: Int) -> JournalEntry {
        let (text, symbol, baseTone) = describe(kind: event.kind)
        return JournalEntry(
            id: id, time: event.time, text: text, detail: detail(event.fields),
            symbol: symbol, tone: tone(kind: event.kind, fields: event.fields, base: baseTone)
        )
    }

    // MARK: Вид события

    private static func describe(kind: String) -> (String, String, StatusTone) {
        if let known = phrases[kind] { return known }
        let parts = kind.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return (kind, "circle.fill", .neutral) }
        let rest = humanized(parts[1])
        switch parts[0] {
        case "coordinator": return ("Ожидание экранов: \(rest)", "hourglass", .progress)
        case "apply": return ("Раскладка: \(rest)", "rectangle.3.group", .progress)
        case "window": return ("Окна: \(rest)", "macwindow", .progress)
        default: return (kind, "circle.fill", .neutral)
        }
    }

    /// Известные виды событий целиком (текст, значок, смысл цвета). Первая часть таблицы — то, что пишут слои программы на самом
    /// деле; последняя («устаревшие») — виды из первых набросков, оставлены, чтобы старые записи читались.
    private static let phrases: [String: (String, String, StatusTone)] = [
        // Программа и экраны
        "app.start": ("Программа запущена", "play.circle", .neutral),
        "display.reconfig": ("macOS изменила набор экранов", "display.2", .progress),
        "display.set": ("Набор экранов записан", "display.2", .neutral),
        "power.sleep": ("Mac засыпает", "moon.zzz.fill", .neutral),
        "power.wake": ("Mac проснулся", "sun.max.fill", .neutral),
        "power.screens.sleep": ("Экраны уснули", "display", .neutral),
        "power.screens.wake": ("Экраны проснулись", "display", .neutral),
        // Ожидание и применение раскладки
        "coordinator.collecting": ("Собираю набор экранов", "hourglass", .progress),
        "coordinator.verified": ("Набор экранов подтверждён", "checkmark.circle", .good),
        "coordinator.degraded": ("Набор экранов не подтверждён", "exclamationmark.triangle", .attention),
        "apply.start": ("Записываю раскладку", "rectangle.3.group", .progress),
        "apply.committed": ("Раскладка записана, проверяю", "rectangle.3.group", .progress),
        "apply.shadow": ("Само не возвращаю: экраны не тронуты", "rectangle.3.group", .attention),
        "apply.retry": ("Повтор применения раскладки", "rectangle.3.group", .attention),
        "apply.failed": ("Раскладку применить не удалось", "rectangle.3.group", .bad),
        // Сохранённые раскладки и настройки
        "layout.load": ("Раскладки загружены", "tray.full", .neutral),
        "layout.saved": ("Раскладка запомнена", "square.and.arrow.down", .good),
        "layout.deleted": ("Раскладка удалена", "trash", .neutral),
        "layout.auto_apply": ("«Возвращать само» переключено", "switch.2", .neutral),
        "settings.auto_apply_failed": ("Переключатель не удалось сохранить", "exclamationmark.octagon", .bad),
        // Проверка записи
        "write_check.start": ("Проверка записи: экраны сдвигаются", "arrow.left.arrow.right", .progress),
        "write_check.done": ("Проверка записи закончена", "arrow.left.arrow.right", .neutral),
        // Окна
        "window.freeze": ("Окна замерли: экраны меняются", "snowflake", .progress),
        "window.epoch": ("Набор экранов подтверждён для окон", "macwindow", .neutral),
        "window.mode": ("Режим окон переключён", "switch.2", .neutral),
        "window.shadow": ("Само не возвращаю: окна не двигаю", "macwindow", .attention),
        "window.restore": ("Окна возвращены", "macwindow", .good),
        "window.restore_skipped": ("Возврат окон пропущен", "macwindow", .attention),
        "window.restore_busy": ("Возврат окон уже идёт", "macwindow", .neutral),
        "window.capture": ("Окна записаны", "macwindow", .neutral),
        "window.capture_discarded": ("Снимок окон отброшен", "macwindow", .neutral),
        "window.collapse": ("Окна сгреблись на один экран", "macwindow", .attention),
        "window.save": ("Окна для набора закреплены", "macwindow", .good),
        "window.unpin": ("Закрепление окон снято", "macwindow", .neutral),
        "window.placement_moved": ("Положение окна изменено владельцем на холсте", "macwindow", .neutral),
        "window.profile_deleted": ("Окна набора экранов удалены", "trash", .neutral),
        "window.revert_generation": ("Окна: возврат к прежнему снимку", "macwindow", .attention),
        "window.undo": ("Возврат окон отменён", "macwindow", .attention),
        "window.owner_override": ("Окно сдвинуто владельцем: не трогаю", "macwindow", .neutral),
        "window.permission": ("Право «Универсальный доступ»", "accessibility", .attention),
        "window.store": ("Файл окон прочитан", "tray.full", .neutral),
        "window.store_error": ("Файл окон не записан", "macwindow", .bad),
        "window.store_readonly": ("Файл окон только для чтения", "macwindow", .attention),
        "window.desktops": ("Рабочие столы: откуда программа их знает", "macwindow.on.rectangle", .neutral),
        "window.save_aborted": ("Окна не запомнены: рабочий стол сменился во время записи", "macwindow", .attention),
        "window.restore_postponed": ("Возврат окон отложен: рабочий стол сменился во время поиска окон", "macwindow", .neutral),
        "window.arrangement_saved": ("Окна запомнены новой расстановкой", "macwindow", .good),
        "window.arrangement_selected": ("Выбрана другая расстановка окон", "macwindow", .neutral),
        "window.arrangement_renamed": ("Расстановка окон переименована", "macwindow", .neutral),
        "window.arrangement_deleted": ("Расстановка окон удалена", "trash", .neutral),
        // Устаревшие виды (первые наброски; `screens.*` писались без `power.`)
        "screens.sleep": ("Экраны уснули", "display", .neutral),
        "screens.wake": ("Экраны проснулись", "display", .neutral),
        "coordinator.assembling": ("Набор экранов собирается", "hourglass", .progress),
        "coordinator.settling": ("Экраны успокаиваются", "hourglass", .progress),
        "apply.plan": ("План раскладки готов", "rectangle.3.group", .progress),
        "apply.done": ("Раскладка применена", "rectangle.3.group", .good),
        "apply.verified": ("Раскладка подтверждена", "rectangle.3.group", .good),
        "apply.rollback": ("Откат раскладки", "rectangle.3.group", .attention),
        "window.dryrun": ("Сухой прогон окон", "macwindow", .progress),
    ]

    /// Хвост вида события по-русски; незнакомое остаётся как есть.
    private static func humanized(_ word: String) -> String {
        let table: [String: String] = [
            "plan": "план", "done": "готово", "failed": "ошибка", "fail": "ошибка", "retry": "повтор", "rollback": "откат",
            "verified": "подтверждено", "dryrun": "сухой прогон", "snapshot": "снимок", "restore": "возврат окон",
            "capture": "запись окон", "assembling": "набор собирается", "settling": "экраны успокаиваются",
            "applied": "применено", "skipped": "пропущено", "blocked": "заблокировано", "undo": "отмена",
        ]
        return table[word] ?? word.replacingOccurrences(of: "_", with: " ")
    }

    // MARK: Поля

    private static let fieldNames: [String: String] = [
        "count": "экранов", "have": "есть", "want": "нужно", "moved": "сдвинуто", "planned": "запланировано",
        "placed": "вернуто", "total": "всего", "ms": "заняло", "reason": "причина", "complete": "набор полный", "ok": "успех",
        "flags": "флаги", "windows": "окон", "pinned": "закреплено",
        "version": "версия", "build": "сборка", "macos": "система", "bundle": "пакет",
        "display": "экран №", "n": "по счёту", "active": "активных", "fp": "набор", "keys": "экраны", "main": "главный №",
        "since_hint_ms": "после сигнала системы", "disturbances": "помех", "wake": "после сна", "kind": "что", "epoch": "подтверждение №",
        "changed": "изменено", "failure": "отказ", "attempt": "попытка", "option": "запись", "moves": "сдвигов", "modes": "режимов",
        "parked": "лишних экранов", "entries": "расхождений", "missing": "не хватает", "state": "состояние", "profiles": "раскладок",
        "displays": "экранов", "new_slots": "новых мест", "on": "включено", "hold_s": "держать", "outcome": "итог",
        "ids_changed": "номера сменились", "elapsed_ms": "заняло", "mode": "режим", "origin": "когда", "would_move": "сдвинула бы",
        "pending": "отложено", "skipped": "пропущено", "untouched": "не тронуто", "clamped": "прижато", "refused": "отказали",
        "unresponsive": "не отвечают", "records": "записей", "added": "добавлено", "bound": "привязано", "pruned": "убрано",
        "plan": "что сдвигаю", "partial": "частично", "why": "почему", "from_displays": "с экранов", "locked_s": "закрыто", "restored": "возвращено",
        "failed": "не удалось", "aborted": "прервано", "trusted": "доверено", "error": "ошибка", "slots": "мест",
        "step": "шаг", "code": "код", "screens": "экраны", "dy": "сдвиг", "win": "окон на экранах", "win_all": "окон всего",
        "found": "версия файла", "current": "набор подключён сейчас",
        "source": "источник", "carried": "перенесено с неоткрытых столов", "filled": "добавлено из последнего удачного",
        "unanswered": "окон без ответа о столе", "retry": "повторю сам", "arrangements": "расстановок", "selected": "была выбрана",
    ]

    /// Единицы у чисел: число и единица стоят вместе («заняло: 25031 мс»).
    private static let units: [String: String] = [
        "ms": "мс", "elapsed_ms": "мс", "since_hint_ms": "мс", "hold_s": "с", "locked_s": "с", "dy": "пт",
    ]

    /// Что читается первым (суть события), а что — в хвосте (технические номера); между ними — по алфавиту ключей.
    private static let leadingKeys: [String] = ["outcome", "failure", "reason", "why", "kind", "state"]
    private static let trailingKeys: [String] = [
        "step", "code", "epoch", "fp", "display", "n", "main", "since_hint_ms", "ms", "elapsed_ms", "keys", "win", "win_all",
    ]

    private static func order(_ keys: [String]) -> [String] {
        func rank(_ key: String) -> Int {
            if let index = leadingKeys.firstIndex(of: key) { return index }
            if let index = trailingKeys.firstIndex(of: key) { return 1_000 + index }
            return 500
        }
        return keys.sorted { (rank($0), $0) < (rank($1), $1) }
    }

    /// Значения некоторых полей по-русски (ключ поля → слово из журнала → как показать).
    private static let valueNames: [String: [String: String]] = [
        "reason": [
            "partial": "набор неполный", "unknown_set": "набор незнаком", "overridden_by_macos": "macOS вернула своё",
            "rate_limited": "слишком часто", "plan_failed": "план не построен", "apply_failed": "запись не удалась",
            "no_profile_to_verify": "нет раскладки для проверки", "unstable": "экраны меняются", "degraded": "набор не подтверждён",
            "no_profile": "окна для набора не записаны", "no_permission": "нет права «Универсальный доступ»",
            "start": "запуск", "wake": "пробуждение", "poll": "опрос", "reconfig": "сигнал системы",
        ],
        "failure": [
            "precondition": "условие не выполнено", "plan_invalid": "расстановка недопустима", "mode_unavailable": "нет нужного режима экрана",
            "cg": "система отказала на записи", "mismatch": "получилось не то, что ждали", "overridden_by_macos": "macOS вернула своё",
            "rate_limited": "слишком много записей за короткое время",
        ],
        "kind": [
            "already_correct": "уже верно", "applied": "применено", "shadow": "само не возвращаю",
            "swap": "обмен двух экранов местами", "nudge": "сдвиг одного экрана",
        ],
        "outcome": [
            "works": "запись держится", "overridden_by_system": "macOS сразу вернула своё", "lost_during_hold": "macOS вернула своё до конца выдержки",
            "not_applied": "экраны не сдвинулись", "failed": "система отказала", "revert_failed": "экраны не удалось вернуть",
            "overriddenBySystem": "macOS вернула своё",
        ],
        "option": ["permanently": "постоянно", "forSession": "на сеанс"],
        "mode": ["shadow": "только записываю", "active": "возвращаю"],
        "origin": ["verified": "после подтверждения", "pending": "повтор отложенных", "verification": "проверка", "manual": "по кнопке"],
        "why": [
            "phase_changed": "экраны сменились", "gate_closed": "условия закрылись", "layout_changed": "окна сдвинулись",
            "desktop_changed": "открытый рабочий стол сменился",
        ],
        "state": [
            "fresh": "первый запуск", "loaded": "прочитаны", "recovered_from_backup": "взяты из копии",
            "corrupt_moved_aside": "файл повреждён, отложен", "read_only_newer_schema": "файл от новой версии",
            "corrupt": "файл повреждён, отложен", "newer_schema": "файл от новой версии", "recovered": "взяты из копии",
        ],
        // Рабочие столы (`window.desktops`): точно и сразу — ответ самой системы; по файлу настроек — с задержкой, только для показа.
        "source": [
            "skylight": "ответ системы, точно и сразу", "file": "файл настроек системы, с задержкой", "none": "столы неизвестны",
        ],
    ]

    /// Биты колбэка CoreGraphics (`ReconfigFlags`) по-русски.
    private static let flagNames: [String: String] = [
        "begin": "начало", "moved": "сдвиг", "set_main": "главный", "set_mode": "режим", "add": "подключён", "remove": "отключён",
        "enabled": "включён", "disabled": "выключен", "mirror": "зеркало", "unmirror": "без зеркала", "desktop_shape": "форма стола",
    ]

    private static func detail(_ fields: [String: LogValue]) -> String? {
        guard !fields.isEmpty else { return nil }
        let parts = order(Array(fields.keys)).compactMap { key -> String? in
            guard let value = fields[key] else { return nil }
            let name = fieldNames[key] ?? key
            switch value {
            case .bool(let flag):
                if key == "complete" { return flag ? "набор полный" : "набор неполный" }
                if key == "ok" { return flag ? "успешно" : "неудачно" }
                return "\(name): \(flag ? "да" : "нет")"
            case .int(let number):
                if let unit = units[key] { return "\(name): \(number) \(unit)" }
                return "\(name) \(number)"
            case .double(let number):
                if let unit = units[key] { return "\(name): \(trimmed(number)) \(unit)" }
                return "\(name) \(trimmed(number))"
            case .string(let text): return "\(name): \(shown(text, key: key))"
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func shown(_ text: String, key: String) -> String {
        switch key {
        case "flags": return text.split(separator: ",").map { flagNames[String($0)] ?? String($0) }.joined(separator: ", ")
        case "keys": return screensList(text)
        case "win": return windowsByScreen(text)
        case "step": return stepName(text)
        case "screens": return text.split(separator: ",").joined(separator: ", ")
        default: return valueNames[key]?[text] ?? text
        }
    }

    /// `имя|номер|id|x,y,WxH@hz;…` (запись набора экранов) → «TriFold-L №2: 2048×1280, угол −2048, −1280; …». Не разобралось — как есть.
    static func screensList(_ text: String) -> String {
        let items = text.split(separator: ";").map(String.init)
        var shown: [String] = []
        for item in items {
            let parts = item.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 4 else { return text }
            let geometry = parts[3].split(separator: "@").first.map(String.init) ?? parts[3]
            let pieces = geometry.split(separator: ",").map(String.init)
            guard pieces.count == 3 else { return text }
            let name = parts[0] == "builtin" ? "Встроенный дисплей" : parts[0]
            let twin = (Int(parts[1]) ?? 0) > 0 ? " (второй такой же)" : ""
            let size = pieces[2].replacingOccurrences(of: "x", with: "×")
            shown.append("\(name) №\(parts[2])\(twin): \(size), угол \(signed(pieces[0])), \(signed(pieces[1]))")
        }
        return shown.joined(separator: "; ")
    }

    /// `номер:число;…;off:N` (окна на экранах по оконному серверу) → «№2 — 3; №10 — 4; вне экранов — 1».
    static func windowsByScreen(_ text: String) -> String {
        let items = text.split(separator: ";").map(String.init)
        var shown: [String] = []
        for item in items {
            let parts = item.split(separator: ":").map(String.init)
            guard parts.count == 2 else { return text }
            shown.append(parts[0] == "off" ? "вне экранов — \(parts[1])" : "№\(parts[0]) — \(parts[1])")
        }
        return shown.joined(separator: "; ")
    }

    /// Шаг записи в систему: `begin`, `mode:левая`, `origin:левая` (или `origin:#22`), `complete`.
    static func stepName(_ text: String) -> String {
        switch text {
        case "begin": return "начало записи"
        case "complete": return "завершение записи"
        default:
            let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return text }
            let target = parts[1].hasPrefix("#") ? "№\(parts[1].dropFirst())" : "«\(parts[1])»"
            switch parts[0] {
            case "mode": return "режим экрана \(target)"
            case "origin": return "положение экрана \(target)"
            default: return text
            }
        }
    }

    private static func signed(_ number: String) -> String {
        number.hasPrefix("-") ? "−" + number.dropFirst() : number
    }

    private static func trimmed(_ number: Double) -> String {
        // Правленый руками файл мог принести число вне пределов целого: `Int(number)` на таком падает, а журнал обещает не ронять окно.
        if number == number.rounded(), abs(number) < 1e15 { return String(Int(number)) }
        return String(format: "%.1f", number)
    }

    // MARK: Смысл цвета

    private static func tone(kind: String, fields: [String: LogValue], base: StatusTone) -> StatusTone {
        if fields["ok"] == .bool(false) { return .bad }
        switch kind {
        case "write_check.done":
            // Итог проверки записи окрашивает то, что нашли, а не то, что она «закончена».
            switch fields["outcome"] {
            case .string("works")?: return .good
            case .string("revert_failed")?, .string("failed")?: return .bad
            default: return .attention
            }
        case "window.restore":
            // «Возвращено» зелёным только когда что-то сдвинуто и проход не прерван.
            if fields["aborted"] == .bool(true) { return .attention }
            if case .int(let planned)? = fields["planned"], planned > 0, fields["moved"] == .int(0) { return .attention }
            return .good
        case "coordinator.degraded":
            // Незнакомый набор — обычный первый запуск или новый набор экранов (раскладка ещё не запомнена), не тревога.
            return fields["reason"] == .string("unknown_set") ? .neutral : .attention
        case "window.permission":
            // Пишется при каждой смене, в том числе при запуске («неизвестно» → «доверено»): выдано — спокойно-зелёное, не тревога.
            return fields["trusted"] == .bool(true) ? .good : .attention
        case "window.restore_skipped":
            // Окна для набора ещё не запомнены — обычный путь (первый запуск, новый набор), не тревога; без права — внимание.
            return fields["reason"] == .string("no_profile") ? .neutral : .attention
        default:
            break
        }
        let lower = kind.lowercased()
        if lower.contains("fail") || lower.contains("error") || lower.contains("corrupt") { return .bad }
        if lower.contains("retry") || lower.contains("rollback") || lower.contains("blocked") || lower.contains("timeout") { return .attention }
        if lower.hasSuffix(".done") || lower.contains("verified") || lower.hasSuffix(".applied") { return .good }
        return base
    }
}
