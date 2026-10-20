import Foundation

/// Короткое сообщение под кнопками после действия: что вышло. Исчезает само.
public struct Banner: Sendable, Equatable, Identifiable {
    public var id: Int
    public var text: String
    public var tone: StatusTone

    public init(id: Int, text: String, tone: StatusTone) {
        self.id = id
        self.text = text
        self.tone = tone
    }

    /// Значок по смыслу.
    public var symbol: String {
        switch tone {
        case .good: "checkmark.circle.fill"
        case .bad: "xmark.octagon.fill"
        case .attention: "exclamationmark.triangle.fill"
        case .progress: "info.circle.fill"
        case .neutral: "info.circle"
        }
    }
}

/// Что сейчас делает программа по нажатию владельца: пока что-то идёт, остальные кнопки не нажимаются.
public enum Activity: Sendable, Equatable {
    case savingLayout
    case previewing
    case applyingLayout
    case savingWindows
    case applyingWindows
    case undoing
    case deleting
    case checkingWrite

    /// Надпись на кнопке, пока действие идёт.
    public var title: String {
        switch self {
        case .savingLayout, .savingWindows: "Сохраняю…"
        case .previewing: "Считаю…"
        case .applyingLayout, .applyingWindows: "Применяю…"
        case .undoing: "Отменяю…"
        case .deleting: "Удаляю…"
        case .checkingWrite: "Проверяю запись…"
        }
    }
}

/// Тексты итогов действий. Если служба прислала свой текст — берём его, иначе составляем обычную фразу.
enum ActionMessages {
    enum Subject {
        case layout
        case windows
        case undo
        case profile
    }

    static func text(for result: ActionResult, subject: Subject) -> (text: String, tone: StatusTone) {
        let tone: StatusTone
        switch result.kind {
        case .done: tone = .good
        case .nothingToDo: tone = .neutral
        case .refused: tone = .attention
        case .failed: tone = .bad
        }
        if let message = result.message, result.kind != .failed {
            return (StatusPresenter.capitalized(message), tone)
        }
        switch (subject, result.kind) {
        case (.layout, .done):
            return ("Раскладка сохранена" + (result.count.map { " · \(RussianText.screens($0))" } ?? ""), tone)
        case (.layout, .nothingToDo):
            return ("Раскладка не изменилась", tone)
        case (.layout, .refused):
            return ("Раскладку сейчас не сохранить", tone)
        case (.windows, .done):
            return ("Окна сохранены" + (result.count.map { " · \(RussianText.windows($0))" } ?? ""), tone)
        case (.windows, .nothingToDo):
            return ("Окна не изменились", tone)
        case (.windows, .refused):
            return ("Окна сейчас не сохранить", tone)
        case (.undo, .done):
            return ("Отменено" + (result.count.map { " · \(RussianText.windows($0))" } ?? ""), tone)
        case (.undo, .nothingToDo):
            return ("Отменять нечего", tone)
        case (.undo, .refused):
            return ("Отменить сейчас нельзя", tone)
        case (.profile, .done):
            return ("Профиль удалён", tone)
        case (.profile, .nothingToDo):
            return ("Такого профиля уже нет", tone)
        case (.profile, .refused):
            return ("Профиль сейчас не удалить", tone)
        case (_, .failed):
            let reason = result.message.map { ": \($0)" } ?? ""
            switch subject {
            case .layout: return ("Не получилось с раскладкой\(reason)", tone)
            case .windows: return ("Не получилось с окнами\(reason)", tone)
            case .undo: return ("Не получилось отменить\(reason)", tone)
            case .profile: return ("Не получилось удалить профиль\(reason)", tone)
            }
        }
    }

    /// Итог проверки записи раскладки. Работает — зелёное; отказ или «не держится» — красное: владельцу это нужно прочитать.
    static func writeCheck(_ result: ActionResult) -> (text: String, tone: StatusTone) {
        let detail = writeCheckDetail(result)
        switch result.kind {
        case .done: return (detail, .good)
        case .nothingToDo: return (detail, .neutral)
        case .refused: return (detail, .attention)
        case .failed: return ("Проверка записи: " + detail.lowercasedFirst, .bad)
        }
    }

    /// Итог проверки без приставки: он же стоит в панели рядом со словами «Последняя проверка».
    static func writeCheckDetail(_ result: ActionResult) -> String {
        if let message = result.message { return StatusPresenter.capitalized(message) }
        switch result.kind {
        case .done: return "Запись раскладки работает"
        case .nothingToDo: return "Проверять нечего"
        case .refused: return "Проверку сейчас не начать"
        case .failed: return "Не удалось"
        }
    }

    /// Итог «Применить сейчас» для раскладки экранов.
    static func applyLayout(_ result: ActionResult) -> (text: String, tone: StatusTone) {
        switch result.kind {
        case .done: (result.message.map(StatusPresenter.capitalized) ?? "Раскладка применена", .good)
        case .nothingToDo: (result.message.map(StatusPresenter.capitalized) ?? "Раскладка уже верна — менять нечего", .neutral)
        case .refused: (result.message.map(StatusPresenter.capitalized) ?? "Применять пока нельзя", .attention)
        case .failed: ("Не получилось применить" + (result.message.map { ": \($0)" } ?? ""), .bad)
        }
    }

    /// Итог «Применить окна»: настоящий или сухой прогон.
    static func applyWindows(_ report: WindowRestoreReport) -> (text: String, tone: StatusTone) {
        if let refusal = report.refusal { return (StatusPresenter.capitalized(refusal), .attention) }
        if report.dryRun {
            return report.planned == 0
                ? ("Окна уже на местах — сдвигать нечего", .neutral)
                : ("Сдвинула бы \(RussianText.windows(report.planned))", .progress)
        }
        if report.planned == 0 { return ("Окна уже на местах", .neutral) }
        if report.moved >= report.planned && report.reasons.isEmpty {
            return ("Окна возвращены · \(RussianText.windows(report.moved))", .good)
        }
        return ("Вернула \(RussianText.windows(report.moved)) из \(report.planned)", .attention)
    }
}

private extension String {
    /// «Не удалось» → «не удалось»; название системы «macOS» остаётся как есть.
    var lowercasedFirst: String {
        guard let first, !hasPrefix("macOS") else { return self }
        return first.lowercased() + dropFirst()
    }
}
