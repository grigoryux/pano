import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Строки раздела «Окна» в карточке «Что изменится». Решение «что сказать» — чистая функция от отчёта слоя окон, чтобы его
// проверяли тесты без экрана; карточка только рисует готовые строки.
//
// Главное правило: карточка не говорит «Окна уже на местах», если прогон не состоялся (отказ слоя — со словами причины) или если
// часть окон не нашлась (причины названы). Зелёная галочка — только когда сдвигать нечего и причин нет.
// ═══════════════════════════════════════════════════════════════════════════════

/// Одна строка карточки: текст, смысл цвета, значок.
struct PreviewLine: Equatable, Identifiable {
    var id: Int
    var text: String
    var tone: StatusTone
    var symbol: String
}

enum PreviewPresenter {
    static func windowLines(_ report: WindowRestoreReport) -> [PreviewLine] {
        var texts: [(String, StatusTone, String)] = []
        if let refusal = report.refusal {
            // Прогон не состоялся (нет права, экраны не подтверждены, окна не записаны…): причина словами.
            texts.append((StatusPresenter.capitalized(refusal), .attention, "exclamationmark.triangle.fill"))
        } else {
            let missed = report.reasons.filter { $0.count > 0 }
            if report.planned > 0 {
                texts.append(("Сдвинула бы \(RussianText.windows(report.planned))", .progress, "macwindow"))
            } else if missed.isEmpty {
                texts.append(("Окна уже на местах — сдвигать нечего", .good, "checkmark.circle.fill"))
            } else {
                texts.append((ActionMessages.nothingToMoveHeadline(missed), .attention, "exclamationmark.triangle.fill"))
            }
            for reason in missed { texts.append((reason.text, .attention, "exclamationmark.circle")) }
        }
        return texts.enumerated().map { PreviewLine(id: $0.offset, text: $0.element.0, tone: $0.element.1, symbol: $0.element.2) }
    }
}
