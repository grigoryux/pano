import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Что программа сделала последним по просьбе владельца и чем это кончилось. Итог в окне живёт 8 секунд (`Banner`) и виден,
// только пока окно открыто; действия же идут и из меню, когда окна нет, — отказ («имя экрана ещё не пришло…») или ошибка
// иначе не были бы видны нигде. Поэтому модель помнит последнее действие, а меню показывает его неактивной строкой
// «Последнее действие: … · 15:42» ещё 10 минут. Ни уведомлений, ни фокуса: строка просто лежит в меню, пока его не откроют.
// ═══════════════════════════════════════════════════════════════════════════════

public struct LastAction: Sendable, Equatable {
    /// Номер сообщения (тот же, что у `Banner`): по нему таймер отличает своё действие от более нового.
    public var id: Int
    public var text: String
    public var tone: StatusTone
    /// Когда действие кончилось (по часам модели).
    public var at: Date

    /// Сколько строка живёт в меню.
    public static let lifetime: TimeInterval = 10 * 60

    /// Длиннее текст в строку меню не влезает: меню раздулось бы на пол-экрана (строка и так до ~100 знаков: «Последнее действие: »,
    /// текст и время). Полный текст остаётся в окне. Режется по границе слова.
    public static let menuTextLimit = 72

    public init(id: Int, text: String, tone: StatusTone, at: Date) {
        self.id = id
        self.text = text
        self.tone = tone
        self.at = at
    }

    /// Значок по смыслу цвета (тот же, что у сообщения в окне).
    public var symbol: String { tone.noticeSymbol }

    /// «Последнее действие: Раскладка запомнена · 4 экрана · 15:42». Слишком длинный текст обрезается многоточием, время остаётся.
    public func menuTitle(timeZone: TimeZone) -> String {
        "Последнее действие: \(clippedText) · \(RussianText.clock(at, timeZone: timeZone))"
    }

    var clippedText: String {
        guard text.count > Self.menuTextLimit else { return text }
        let head = String(text.prefix(Self.menuTextLimit - 1))
        let tail = text[text.index(text.startIndex, offsetBy: head.count)...]
        // Слово посередине не рвём: режем по последнему пробелу (если он не слишком близко к началу).
        var cut = head
        if let first = tail.first, !first.isWhitespace, let space = head.lastIndex(where: \.isWhitespace),
           head.distance(from: head.startIndex, to: space) >= Self.menuTextLimit / 2 {
            cut = String(head[..<space])
        }
        let trimmed = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "—-,;:"))
        return cut.trimmingCharacters(in: trimmed) + "…"
    }
}
