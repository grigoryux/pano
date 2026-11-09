import CoreGraphics
import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Строки «что изменится» (пока мышь над «Вернуть», под схемой «Сейчас на мониторах» — что сделает «Вернуть» с мониторами): мониторы и
// окна. Решение «что сказать» — чистая функция от разницы мониторов и отчёта слоя окон, чтобы его проверяли тесты без экрана; вид только
// рисует готовые строки.
//
// Главное правило: карточка не говорит «Окна уже на местах», если прогон не состоялся (отказ слоя — со словами причины) или если
// часть окон не нашлась (причины названы). Зелёная галочка — только когда сдвигать нечего и причин нет. Мониторы — словами, без
// координат: «TriFold-L и TriFold-M поменяются местами», «TriFold-R встанет правее».
// ═══════════════════════════════════════════════════════════════════════════════

/// Одна строка карточки: текст, смысл цвета, значок.
struct PreviewLine: Equatable, Identifiable {
    var id: Int
    var text: String
    var tone: StatusTone
    var symbol: String
}

enum PreviewPresenter {
    /// Раздел «Мониторы» целиком: что сдвинется (пара мониторов, поменявшихся местами, — одной строкой), чего нет, и как «Вернуть»
    /// запишет положение — с причиной, если только до выхода из системы. Разницы нет — одна зелёная строка.
    static func layoutLines(_ diff: LayoutDiff) -> [PreviewLine] {
        guard !diff.isEmpty else {
            return [PreviewLine(id: 0, text: "Мониторы на местах", tone: .good, symbol: "checkmark.circle.fill")]
        }
        var texts: [(String, StatusTone, String)] = []
        var paired: Set<String> = []
        for (index, change) in diff.changes.enumerated() where !paired.contains(change.id) {
            if let partner = diff.changes[(index + 1)...].first(where: { !paired.contains($0.id) && swapped(change, $0) }) {
                paired.formUnion([change.id, partner.id])
                texts.append(("\(change.name) и \(partner.name) поменяются местами", .progress, "arrow.left.arrow.right"))
                continue
            }
            switch change.kind {
            case .move: texts.append((change.text, .progress, "arrow.right"))
            case .resize: texts.append((change.text, .progress, "arrow.up.left.and.arrow.down.right"))
            case .missing: texts.append((change.text, .neutral, "minus.circle"))
            // Второй вход снова виден: «Вернуть» спрячет его (повтор оригинала).
            case .hide: texts.append((change.text, .progress, "rectangle.on.rectangle"))
            }
        }
        // «Насовсем» — обычный случай, о нём ни слова (меньше текста); оговорка — только когда положение продержится лишь до выхода.
        if let persistence = diff.persistence, persistence == .session {
            let line = persistenceLine(persistence, reasons: diff.sessionReasons)
            texts.append((line.text, line.tone, line.symbol))
        }
        return texts.enumerated().map { PreviewLine(id: $0.offset, text: $0.element.0, tone: $0.element.1, symbol: $0.element.2) }
    }

    /// Два монитора меняются местами: каждый встаёт туда, где сейчас стоит другой. Допуск — десятая часть расстояния между ними (не
    /// меньше 32 точек): macOS после пробуждения ставит близнецов на места друг друга не всегда точь-в-точь.
    static func swapped(_ first: LayoutDiff.Change, _ second: LayoutDiff.Change) -> Bool {
        guard case .move(let firstFrom, let firstTo) = first.kind, case .move(let secondFrom, let secondTo) = second.kind else { return false }
        let apart = hypot(firstFrom.x - secondFrom.x, firstFrom.y - secondFrom.y)
        guard apart > 0 else { return false }
        let tolerance = max(32, apart / 10)
        func near(_ a: CGPoint, _ b: CGPoint) -> Bool { hypot(a.x - b.x, a.y - b.y) <= tolerance }
        return near(firstTo, secondFrom) && near(secondTo, firstFrom)
    }

    /// Строка карточки о том, как «Вернуть» поставит мониторы: насовсем или только до выхода из системы. Постоянная запись меняет
    /// настройки macOS, поэтому владелец узнаёт об этом ДО нажатия, а не из журнала после. «Только до выхода» — с причиной словами:
    /// кого нет, кто лишний (`reasons`; пусто — причина не названа).
    static func persistenceLine(_ persistence: LayoutDiff.Persistence, reasons: [LayoutDiff.SessionReason] = []) -> PreviewLine {
        switch persistence {
        case .permanent:
            PreviewLine(
                id: 0, text: "Мониторы встанут насовсем",
                tone: .neutral, symbol: "internaldrive")
        case .session:
            PreviewLine(
                id: 0, text: "Мониторы встанут только до выхода из системы: " + sessionReason(reasons),
                tone: .neutral, symbol: "clock")
        }
    }

    /// «не подключён TriFold-R», «подключён лишний монитор — LG TV», «одинаковые мониторы не различить наверняка»; несколько — через
    /// точку с запятой.
    static func sessionReason(_ reasons: [LayoutDiff.SessionReason]) -> String {
        let texts = reasons.compactMap { reason -> String? in
            switch reason {
            case .missing(let names) where !names.isEmpty:
                names.count == 1 ? "не подключён \(names[0])" : "не подключены \(list(names))"
            case .extra(let names) where !names.isEmpty:
                names.count == 1 ? "подключён лишний монитор — \(names[0])" : "подключены лишние мониторы — \(list(names))"
            case .uncertain:
                "одинаковые мониторы не различить наверняка"
            case .missing, .extra:
                nil
            }
        }
        return texts.isEmpty ? "набор мониторов не совсем такой, как запомнен" : texts.joined(separator: "; ")
    }

    /// «TriFold-L и TriFold-R», «TriFold-L, TriFold-M и TriFold-R».
    private static func list(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " и " + last
    }

    /// `autoRestore` — что сказать про окна неоткрытых столов: встанут сами или «откройте стол и нажмите «Вернуть»».
    static func windowLines(_ report: WindowRestoreReport, autoRestore: Bool = false) -> [PreviewLine] {
        var texts: [(String, StatusTone, String)] = []
        if let refusal = report.refusal {
            // Прогон не состоялся (нет права, мониторы ещё меняются, окна не записаны…): причина словами.
            texts.append((StatusPresenter.capitalized(refusal), .attention, "exclamationmark.triangle.fill"))
        } else {
            let missed = report.reasons.filter { $0.count > 0 }
            if report.planned > 0 {
                texts.append(("Сдвину \(RussianText.windows(report.planned))", .progress, "macwindow"))
            } else if missed.isEmpty {
                texts.append(("Окна на местах", .good, "checkmark.circle.fill"))
            } else {
                texts.append((ActionMessages.nothingToMoveHeadline(missed), .attention, "exclamationmark.triangle.fill"))
            }
            for reason in missed { texts.append((reason.text(autoRestore: autoRestore), .attention, "exclamationmark.circle")) }
        }
        return texts.enumerated().map { PreviewLine(id: $0.offset, text: $0.element.0, tone: $0.element.1, symbol: $0.element.2) }
    }
}
