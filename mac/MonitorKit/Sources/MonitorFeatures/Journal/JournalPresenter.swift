import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Журнал для человека: строка JSONL → «что случилось». Виды событий описаны в `MonitorCore/EventLog.swift`
// (display.*, power.*, screens.*, coordinator.*, apply.*, window.*); поля у слоёв свои, поэтому неизвестное
// не прячется, а показывается как есть (вид события и поля по порядку).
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
    /// Записи для списка: новые сверху.
    public static func entries(from events: [LogEvent]) -> [JournalEntry] {
        Array(events.enumerated().map { entry($1, id: $0) }.reversed())
    }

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
        "app.start": ("Программа запущена", "power", .neutral),
        "display.reconfig": ("macOS изменила набор экранов", "display.2", .progress),
        "display.set": ("Набор экранов записан", "display.2", .neutral),
        "power.sleep": ("Mac засыпает", "moon.zzz.fill", .neutral),
        "power.wake": ("Mac проснулся", "sun.max.fill", .neutral),
        "screens.sleep": ("Экраны уснули", "display", .neutral),
        "screens.wake": ("Экраны проснулись", "display", .neutral),
        // Ожидание и применение раскладки
        "coordinator.collecting": ("Собираю набор экранов", "hourglass", .progress),
        "coordinator.verified": ("Набор экранов подтверждён", "checkmark.circle", .good),
        "coordinator.degraded": ("Набор экранов не подтверждён", "exclamationmark.triangle", .attention),
        "apply.start": ("Записываю раскладку", "rectangle.3.group", .progress),
        "apply.committed": ("Раскладка записана, проверяю", "rectangle.3.group", .progress),
        "apply.shadow": ("Режим тени: экраны не тронуты", "rectangle.3.group", .attention),
        "apply.retry": ("Повтор применения раскладки", "rectangle.3.group", .attention),
        "apply.failed": ("Раскладку применить не удалось", "rectangle.3.group", .bad),
        // Сохранённые раскладки и настройки
        "layout.load": ("Раскладки загружены", "tray.full", .neutral),
        "layout.saved": ("Раскладка сохранена", "square.and.arrow.down", .good),
        "layout.deleted": ("Раскладка удалена", "trash", .neutral),
        "layout.auto_apply": ("Автовосстановление переключено", "switch.2", .neutral),
        "settings.auto_apply_failed": ("Переключатель не удалось сохранить", "exclamationmark.octagon", .bad),
        // Проверка записи
        "write_check.start": ("Проверка записи: экраны сдвигаются", "arrow.left.arrow.right", .progress),
        "write_check.done": ("Проверка записи закончена", "arrow.left.arrow.right", .neutral),
        // Окна
        "window.freeze": ("Окна замерли: экраны меняются", "snowflake", .progress),
        "window.epoch": ("Набор экранов подтверждён для окон", "macwindow", .neutral),
        "window.mode": ("Режим окон переключён", "switch.2", .neutral),
        "window.shadow": ("Окна: режим тени, ничего не двигаю", "macwindow", .attention),
        "window.restore": ("Окна возвращены", "macwindow", .good),
        "window.restore_skipped": ("Возврат окон пропущен", "macwindow", .attention),
        "window.restore_busy": ("Возврат окон уже идёт", "macwindow", .neutral),
        "window.capture": ("Окна записаны", "macwindow", .neutral),
        "window.capture_discarded": ("Снимок окон отброшен", "macwindow", .neutral),
        "window.collapse": ("Окна сгреблись на один экран", "macwindow", .attention),
        "window.save": ("Окна для набора закреплены", "macwindow", .good),
        "window.unpin": ("Закрепление окон снято", "macwindow", .neutral),
        "window.revert_generation": ("Окна: возврат к прежнему снимку", "macwindow", .attention),
        "window.undo": ("Возврат окон отменён", "macwindow", .attention),
        "window.owner_override": ("Окно сдвинуто владельцем: не трогаю", "macwindow", .neutral),
        "window.permission": ("Право «Универсальный доступ» изменилось", "hand.raised", .attention),
        "window.store": ("Файл окон прочитан", "tray.full", .neutral),
        "window.store_error": ("Файл окон не записан", "macwindow", .bad),
        "window.store_readonly": ("Файл окон только для чтения", "macwindow", .attention),
        // Устаревшие виды (первые наброски)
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
        "placed": "вернуто", "total": "всего", "ms": "мс", "reason": "причина", "complete": "набор полный", "ok": "успех",
        "flags": "флаги", "windows": "окон", "pinned": "закреплено",
        "version": "версия", "build": "сборка", "macos": "система", "bundle": "пакет",
        "display": "экран №", "n": "по счёту", "active": "активных", "fp": "набор", "keys": "экраны", "main": "главный №",
        "since_hint_ms": "после колбэка, мс", "disturbances": "помех", "wake": "после сна", "kind": "что", "epoch": "эпоха",
        "changed": "изменено", "failure": "отказ", "attempt": "попытка", "option": "запись", "moves": "сдвигов", "modes": "режимов",
        "parked": "лишних экранов", "entries": "расхождений", "missing": "не хватает", "state": "состояние", "profiles": "раскладок",
        "displays": "экранов", "new_slots": "новых мест", "on": "включено", "hold_s": "держать, с", "outcome": "итог",
        "ids_changed": "номера сменились", "elapsed_ms": "мс", "mode": "режим", "origin": "когда", "would_move": "сдвинула бы",
        "pending": "отложено", "skipped": "пропущено", "untouched": "не тронуто", "clamped": "прижато", "refused": "отказали",
        "unresponsive": "не отвечают", "records": "записей", "added": "добавлено", "bound": "привязано", "pruned": "убрано",
        "plan": "что сдвигаю", "partial": "частично", "why": "почему", "from_displays": "с экранов", "locked_s": "закрыто, с", "restored": "возвращено",
        "failed": "не удалось", "aborted": "прервано", "trusted": "доверено", "error": "ошибка", "slots": "мест",
    ]

    /// Значения некоторых полей по-русски (ключ поля → слово из журнала → как показать).
    private static let valueNames: [String: [String: String]] = [
        "reason": [
            "partial": "набор неполный", "unknown_set": "набор незнаком", "overridden_by_macos": "macOS вернула своё",
            "rate_limited": "слишком часто", "plan_failed": "план не построен", "apply_failed": "запись не удалась",
            "no_profile_to_verify": "нет раскладки для проверки", "unstable": "экраны меняются", "degraded": "набор не подтверждён",
            "no_profile": "окна для набора не записаны", "no_permission": "нет права «Универсальный доступ»",
            "start": "запуск", "wake": "пробуждение", "poll": "опрос", "reconfig": "колбэк системы",
        ],
        "kind": ["already_correct": "уже верно", "applied": "применено", "shadow": "режим тени"],
        "outcome": ["works": "работает", "overriddenBySystem": "macOS вернула своё"],
        "option": ["permanently": "постоянно", "forSession": "на сеанс"],
        "mode": ["shadow": "тень", "active": "возвращаю"],
        "origin": ["verified": "после подтверждения", "pending": "повтор отложенных", "verification": "проверка", "manual": "по кнопке"],
        "why": ["phase_changed": "экраны сменились", "gate_closed": "условия закрылись", "layout_changed": "окна сдвинулись"],
        "state": [
            "fresh": "первый запуск", "loaded": "прочитаны", "recovered_from_backup": "взяты из копии",
            "corrupt_moved_aside": "файл повреждён, отложен", "read_only_newer_schema": "файл от новой версии",
            "corrupt": "файл повреждён, отложен", "newer_schema": "файл от новой версии", "recovered": "взяты из копии",
        ],
    ]

    /// Биты колбэка CoreGraphics (`ReconfigFlags`) по-русски.
    private static let flagNames: [String: String] = [
        "begin": "начало", "moved": "сдвиг", "set_main": "главный", "set_mode": "режим", "add": "подключён", "remove": "отключён",
        "enabled": "включён", "disabled": "выключен", "mirror": "зеркало", "unmirror": "без зеркала", "desktop_shape": "форма стола",
    ]

    private static func detail(_ fields: [String: LogValue]) -> String? {
        guard !fields.isEmpty else { return nil }
        let parts = fields.keys.sorted().compactMap { key -> String? in
            guard let value = fields[key] else { return nil }
            let name = fieldNames[key] ?? key
            switch value {
            case .bool(let flag):
                if key == "complete" { return flag ? "набор полный" : "набор неполный" }
                if key == "ok" { return flag ? "успешно" : "неудачно" }
                return "\(name): \(flag ? "да" : "нет")"
            case .int(let number): return key == "ms" ? "\(number) мс" : "\(name) \(number)"
            case .double(let number): return key == "ms" ? "\(trimmed(number)) мс" : "\(name) \(trimmed(number))"
            case .string(let text): return "\(name): \(shown(text, key: key))"
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func shown(_ text: String, key: String) -> String {
        if key == "flags" { return text.split(separator: ",").map { flagNames[String($0)] ?? String($0) }.joined(separator: ", ") }
        return valueNames[key]?[text] ?? text
    }

    private static func trimmed(_ number: Double) -> String {
        number == number.rounded() ? String(Int(number)) : String(format: "%.1f", number)
    }

    // MARK: Смысл цвета

    private static func tone(kind: String, fields: [String: LogValue], base: StatusTone) -> StatusTone {
        if fields["ok"] == .bool(false) { return .bad }
        let lower = kind.lowercased()
        if lower.contains("fail") || lower.contains("error") || lower.contains("corrupt") { return .bad }
        if lower.contains("retry") || lower.contains("rollback") || lower.contains("blocked") || lower.contains("timeout") { return .attention }
        if lower.hasSuffix(".done") || lower.contains("verified") || lower.hasSuffix(".applied") { return .good }
        return base
    }
}
