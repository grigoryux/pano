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

    /// Известные виды событий целиком (текст, значок, смысл цвета).
    private static let phrases: [String: (String, String, StatusTone)] = [
        "display.reconfig": ("macOS изменила набор экранов", "display.2", .progress),
        "display.set": ("Набор экранов записан", "display.2", .neutral),
        "power.sleep": ("Mac засыпает", "moon.zzz.fill", .neutral),
        "power.wake": ("Mac проснулся", "sun.max.fill", .neutral),
        "screens.sleep": ("Экраны уснули", "display", .neutral),
        "screens.wake": ("Экраны проснулись", "display", .neutral),
        "coordinator.assembling": ("Набор экранов собирается", "hourglass", .progress),
        "coordinator.settling": ("Экраны успокаиваются", "hourglass", .progress),
        "apply.plan": ("План раскладки готов", "rectangle.3.group", .progress),
        "apply.done": ("Раскладка применена", "rectangle.3.group", .good),
        "apply.verified": ("Раскладка подтверждена", "rectangle.3.group", .good),
        "apply.retry": ("Повтор применения раскладки", "rectangle.3.group", .attention),
        "apply.rollback": ("Откат раскладки", "rectangle.3.group", .attention),
        "apply.failed": ("Раскладку применить не удалось", "rectangle.3.group", .bad),
        "window.dryrun": ("Сухой прогон окон", "macwindow", .progress),
        "window.restore": ("Окна возвращены", "macwindow", .good),
        "window.capture": ("Окна записаны", "macwindow", .neutral),
        "window.undo": ("Возврат окон отменён", "macwindow", .attention),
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
            case .string(let text): return "\(name): \(text)"
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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
