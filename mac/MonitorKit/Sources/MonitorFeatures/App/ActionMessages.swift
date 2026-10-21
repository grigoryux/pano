import Foundation

/// Короткое сообщение под кнопками после действия: что вышло. Исчезает само, кроме итога, который нужно дочитать (`sticky`).
public struct Banner: Sendable, Equatable, Identifiable {
    public var id: Int
    public var text: String
    public var tone: StatusTone
    /// Не исчезает само: висит, пока владелец не закроет его крестиком (провал проверки мониторов — в тексте совет, что делать дальше).
    public var sticky: Bool

    public init(id: Int, text: String, tone: StatusTone, sticky: Bool = false) {
        self.id = id
        self.text = text
        self.tone = tone
        self.sticky = sticky
    }

    /// Значок по смыслу.
    public var symbol: String { tone.noticeSymbol }
}

extension StatusTone {
    /// Значок итога действия по смыслу цвета: сообщение в окне и строка «Последнее действие» в меню.
    var noticeSymbol: String {
        switch self {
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
    case remembering
    case restoringAll
    case savingLayout
    case previewing
    case applyingLayout
    case savingWindows
    case applyingWindows
    case undoing
    case deleting
    case checkingWrite
    case savingArrangement
    case switchingArrangement
    case settingMode

    /// Надпись на кнопке, пока действие идёт.
    public var title: String {
        switch self {
        case .remembering: "Запоминаю…"
        case .restoringAll: "Возвращаю…"
        case .savingLayout, .savingWindows: "Сохраняю…"
        case .previewing: "Считаю…"
        case .applyingLayout, .applyingWindows: "Применяю…"
        case .undoing: "Отменяю…"
        case .deleting: "Удаляю…"
        case .checkingWrite: "Проверяю мониторы…"
        case .savingArrangement: "Запоминаю…"
        case .switchingArrangement: "Переключаю…"
        case .settingMode: "Меняю разрешение…"
        }
    }
}

/// Тексты итогов действий. Если служба прислала свой текст — берём его, иначе составляем обычную фразу.
enum ActionMessages {
    /// «Расстановка запомнена» или «Расстановка «Работа» запомнена» — когда расстановок несколько, видно, какая обновлена.
    static func rememberedTitle(_ arrangement: String?) -> String {
        arrangement.map { "Расстановка «\($0)» запомнена" } ?? "Расстановка запомнена"
    }

    /// Итог «Запомнить как новую».
    static func arrangementSaved(_ result: ActionResult, name: String) -> (text: String, tone: StatusTone) {
        switch result.kind {
        case .done:
            let windows = result.count.map { " · \(RussianText.windows($0))" } ?? ""
            return ("Новая расстановка «\(name)» запомнена\(windows)", .good)
        case .nothingToDo:
            return ("Окон нет — запоминать нечего", .neutral)
        case .refused:
            return ("Новая расстановка не запомнена — " + (result.message ?? "сейчас нельзя"), .attention)
        case .failed:
            return ("Новая расстановка не запомнена — " + (result.message ?? "не удалось"), .bad)
        }
    }

    /// Итог «Запустить DisplayLink Manager». Отказ службы уже говорит, что случилось и что делать («DisplayLink Manager не запустился —
    /// откройте его из папки «Программы»»): он идёт как есть, без приставки, повторяющей то же название.
    static func displayLinkStarted(_ result: ActionResult) -> (text: String, tone: StatusTone) {
        switch result.kind {
        case .done: ("DisplayLink Manager запускается — монитор появится через несколько секунд", .good)
        case .nothingToDo: ("DisplayLink Manager уже работает", .neutral)
        case .refused, .failed: (result.message.map(StatusPresenter.capitalized) ?? "Не получилось запустить DisplayLink Manager", .bad)
        }
    }

    /// Итог включения другой расстановки (выбрать и поставить окна): «Расстановка «Монтаж» включена · окна возвращены · 6 окон».
    static func switched(_ report: WindowRestoreReport, name: String, autoRestore: Bool) -> (text: String, tone: StatusTone) {
        let head = "Расстановка «\(name)» включена"
        if let refusal = report.refusal { return (head + ", но окна не поставлены — " + refusal.lowercasedFirst, .attention) }
        let windows = applyWindows(report, autoRestore: autoRestore)
        return (head + " · " + windows.text.lowercasedFirst, windows.tone == .neutral ? .good : windows.tone)
    }

    /// Итог смены разрешения: «TriFold-L: 2560×1600 · запомнено» (и добавка службы, если есть: «соседние мониторы переставлены вплотную»).
    static func modeSet(_ result: ActionResult, screen: String, option: DisplayModeOption?) -> (text: String, tone: StatusTone) {
        let size = option.map { RussianText.size($0.width, $0.height) } ?? "новое разрешение"
        switch result.kind {
        case .done: return ("\(screen): \(size) · запомнено" + (result.message.map { " · " + $0 } ?? ""), .good)
        case .nothingToDo: return ("\(screen): уже \(size)", .neutral)
        case .refused: return ("\(screen): разрешение не изменено — " + (result.message ?? "сейчас нельзя"), .attention)
        case .failed: return ("\(screen): разрешение не изменено — " + (result.message ?? "не удалось"), .bad)
        }
    }

    enum Subject {
        /// Запомнить положение мониторов («Запомнить», «Запомнить только мониторы»). Поставить мониторы на места — `applyLayout`.
        case layout
        case windows
        case undo
        case profile
        case arrangement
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
            return ("Мониторы запомнены" + (result.count.map { " · \(RussianText.monitors($0))" } ?? ""), tone)
        case (.layout, .nothingToDo):
            return ("Положение мониторов не изменилось", tone)
        case (.layout, .refused):
            return ("Мониторы сейчас не запомнить", tone)
        case (.windows, .done):
            return ("Окна запомнены" + (result.count.map { " · \(RussianText.windows($0))" } ?? ""), tone)
        case (.windows, .nothingToDo):
            return ("Окна не изменились", tone)
        case (.windows, .refused):
            return ("Окна сейчас не запомнить", tone)
        case (.undo, .done):
            return ("Отменено" + (result.count.map { " · \(RussianText.windows($0))" } ?? ""), tone)
        case (.undo, .nothingToDo):
            return ("Отменять нечего", tone)
        case (.undo, .refused):
            return ("Отменить сейчас нельзя", tone)
        case (.profile, .done):
            return ("Набор мониторов удалён", tone)
        case (.profile, .nothingToDo):
            return ("Такого набора уже нет", tone)
        case (.profile, .refused):
            return ("Набор сейчас не удалить", tone)
        case (.arrangement, .done):
            return ("Готово", tone)
        case (.arrangement, .nothingToDo):
            return ("Менять нечего", tone)
        case (.arrangement, .refused):
            return ("С расстановкой сейчас ничего не сделать", tone)
        case (_, .failed):
            let reason = result.message.map { ": \($0)" } ?? ""
            switch subject {
            case .layout: return ("Не получилось запомнить мониторы\(reason)", tone)
            case .windows: return ("Не получилось с окнами\(reason)", tone)
            case .undo: return ("Не получилось отменить\(reason)", tone)
            case .profile: return ("Не получилось удалить набор\(reason)", tone)
            case .arrangement: return ("Не получилось с расстановкой\(reason)", tone)
            }
        }
    }

    /// Итог «Запомнить»: мониторы и окна одним сообщением. Окна не запомнились — главное в начале: «Мониторы запомнены, а окна нет: …»
    /// (число мониторов тут лишнее: строка в панели из меню короткая, и причина важнее).
    /// - Parameter arrangement: какая расстановка обновлена (выбранная до нажатия); `nil` — первая, у неё имени ещё нет.
    static func remembered(
        layout: ActionResult, windows: ActionResult?, permission: PermissionState, arrangement: String? = nil
    ) -> (text: String, tone: StatusTone) {
        guard layout.isSuccess else { return text(for: layout, subject: .layout) }
        let monitors = layout.count.map { RussianText.monitors($0) }
        guard let windows else {
            // Окна не запоминались: нет права (самое частое) — сказать прямо, чтобы владелец знал, что окна не запомнены.
            return (permission == .granted ? "Мониторы запомнены, а окна нет" : "Мониторы запомнены, а окна нет: нужен доступ", .attention)
        }
        switch windows.kind {
        case .done:
            let parts = [monitors, windows.count.map { RussianText.windows($0) }].compactMap { $0 }
            return (Self.rememberedTitle(arrangement) + (parts.isEmpty ? "" : " · " + parts.joined(separator: " · ")), .good)
        case .nothingToDo:
            return (Self.rememberedTitle(arrangement) + (monitors.map { " · \($0)" } ?? ""), .good)
        case .refused, .failed:
            let reason = windows.message.map { ": " + StatusPresenter.capitalized($0).lowercasedFirst } ?? ""
            return ("Мониторы запомнены, а окна нет" + reason, .attention)
        }
    }

    /// Итог «Вернуть»: что встало на места — мониторы и окна — одной короткой строкой: «Расстановка «Работа» возвращена · 2 монитора и
    /// 9 окон». Не получилось — сначала что именно («Мониторы поставлены на места, а окна нет: …»), потом почему.
    /// - Parameter windowsSkipped: почему окон не коснулись (нет права, окна не записаны, мониторы ещё меняются) — тогда «Всё уже на месте»
    ///   было бы неправдой.
    /// - Parameter autoRestore: «Возвращать само» — от него зависит, что сказано про окна неоткрытых столов.
    /// - Parameter arrangement: какая расстановка возвращена, когда их несколько («Расстановка «Работа» возвращена · …»).
    static func restored(
        layout: ActionResult, windows: WindowRestoreReport?, windowsSkipped: String? = nil, autoRestore: Bool = false,
        arrangement: String? = nil
    ) -> (text: String, tone: StatusTone) {
        let title = "Расстановка" + (arrangement.map { " «\($0)»" } ?? "")
        // Мониторы на места не встали — окна не трогали (они привязаны к мониторам): итог — как у «Поставить мониторы на места».
        guard layout.isSuccess else { return applyLayout(layout) }
        let monitorsMoved = layout.kind == .done
        guard let windows else {
            if let skipped = windowsSkipped {
                let head = monitorsMoved ? "Мониторы поставлены на места" : "Мониторы на местах"
                return (head + ", а окна не тронуты: " + skipped.lowercasedFirst, .attention)
            }
            return monitorsMoved ? ("Мониторы поставлены на места", .good) : ("Всё уже на месте", .neutral)
        }
        if let refusal = windows.refusal {
            return monitorsMoved
                ? ("Мониторы поставлены на места, а окна нет: " + refusal.lowercasedFirst, .attention)
                : (StatusPresenter.capitalized(refusal), .attention)
        }
        let windowsMessage = applyWindows(windows, autoRestore: autoRestore)
        if windows.planned == 0, !monitorsMoved { return windowsMessage }
        if windows.moved >= windows.planned, windows.reasons.isEmpty {
            guard windows.planned > 0 else { return ("Мониторы поставлены на места", .good) }
            let monitors = layout.count.map { RussianText.monitors($0) } ?? "мониторы"
            let what = monitorsMoved ? "\(monitors) и \(RussianText.windows(windows.moved))" : RussianText.windows(windows.moved)
            return ("\(title) возвращена · \(what)", .good)
        }
        let parts = (monitorsMoved ? ["мониторы на местах"] : []) + [windowsMessage.text.lowercasedFirst]
        return ("\(title) возвращена не полностью: " + parts.joined(separator: "; "), .attention)
    }

    /// Итог проверки мониторов. Работает — зелёное; отказ или «не держится» — красное: владельцу это нужно прочитать. Провал — с
    /// приставкой «Проверка мониторов:», чтобы в строке «Последнее действие» было видно, о чём речь; если сам итог уже говорит о
    /// проверке («Мониторы не вернулись на места после проверки…»), приставка его только удлинила бы.
    static func writeCheck(_ result: ActionResult) -> (text: String, tone: StatusTone) {
        let detail = writeCheckDetail(result)
        switch result.kind {
        case .done: return (detail, .good)
        case .nothingToDo: return (detail, .neutral)
        case .refused: return (detail, .attention)
        case .failed:
            if detail.localizedCaseInsensitiveContains("провер") { return (detail, .bad) }
            return ("Проверка мониторов: " + detail.lowercasedFirst, .bad)
        }
    }

    /// Итог проверки без приставки: он же стоит в панели рядом со словами «Последняя проверка».
    static func writeCheckDetail(_ result: ActionResult) -> String {
        if let message = result.message { return StatusPresenter.capitalized(message) }
        switch result.kind {
        case .done: return "Мониторы держат положение"
        case .nothingToDo: return "Проверять нечего"
        case .refused: return "Проверку сейчас не начать"
        case .failed: return "Не удалось"
        }
    }

    /// Итог «Поставить мониторы на места» («Вернуть только мониторы»; и у «Вернуть», когда мониторы не встали).
    static func applyLayout(_ result: ActionResult) -> (text: String, tone: StatusTone) {
        switch result.kind {
        case .done: (result.message.map(StatusPresenter.capitalized) ?? "Мониторы поставлены на места", .good)
        case .nothingToDo: (result.message.map(StatusPresenter.capitalized) ?? "Мониторы уже на местах — менять нечего", .neutral)
        case .refused: (result.message.map(StatusPresenter.capitalized) ?? "Ставить мониторы на места пока нельзя", .attention)
        case .failed: ("Не получилось поставить мониторы на места" + (result.message.map { ": \($0)" } ?? ""), .bad)
        }
    }

    /// Итог «Применить окна»: настоящий или сухой прогон.
    ///
    /// «Окна уже на местах» говорится только когда причин нет: сдвигать нечего, а часть окон не нашлась — это не «на местах»
    /// (приложение закрыто, окно на другом столе), и владелец должен узнать, что до этих окон программа не дотянулась.
    static func applyWindows(_ report: WindowRestoreReport, autoRestore: Bool = false) -> (text: String, tone: StatusTone) {
        if let refusal = report.refusal { return (StatusPresenter.capitalized(refusal), .attention) }
        let missed = report.reasons.filter { $0.count > 0 }
        if report.dryRun {
            if report.planned > 0 { return ("Сдвинула бы \(RussianText.windows(report.planned))", .progress) }
            return missed.isEmpty ? ("Окна уже на местах — сдвигать нечего", .neutral) : (nothingToMove(missed, autoRestore: autoRestore), .attention)
        }
        if report.planned == 0 {
            return missed.isEmpty ? ("Окна уже на местах", .neutral) : (nothingToMove(missed, autoRestore: autoRestore), .attention)
        }
        if report.moved >= report.planned && report.reasons.isEmpty {
            return ("Окна возвращены · \(RussianText.windows(report.moved))", .good)
        }
        return ("Вернула \(RussianText.windows(report.moved)) из \(report.planned)", .attention)
    }

    /// «Сдвигать нечего, но 3 окна не нашла» — начало фразы, когда двигать нечего, а часть окон не нашлась. Окна известного
    /// неоткрытого стола найдены — в «не нашла» они не идут (только они — просто «Сдвигать нечего»).
    static func nothingToMoveHeadline(_ reasons: [PartialReason]) -> String {
        let total = reasons.filter { $0.count > 0 && !$0.isWaitingForDesktop }.reduce(0) { $0 + $1.count }
        return total > 0 ? "Сдвигать нечего, но \(RussianText.windows(total)) не нашла" : "Сдвигать нечего"
    }

    /// То же одной строкой с причинами: «…не нашла: приложение не запущено (2), другой стол (1)». Причина одна — без числа,
    /// оно уже стоит в начале фразы. Окна неоткрытых столов — по столу и с тем, что делать: «…; 2 окна ждут стол 2 на левой:
    /// встанут, когда его откроете» (по одной причине на стол, поэтому «другой стол» не повторяется).
    static func nothingToMove(_ reasons: [PartialReason], autoRestore: Bool = false) -> String {
        let reasons = reasons.filter { $0.count > 0 }
        let missed = reasons.filter { !$0.isWaitingForDesktop }
        let waiting = reasons.filter(\.isWaitingForDesktop).map { $0.text(autoRestore: autoRestore) }
        guard !missed.isEmpty else {
            return waiting.isEmpty ? "Сдвигать нечего" : "Сдвигать нечего — " + waiting.joined(separator: "; ")
        }
        let list = missed.count == 1
            ? missed[0].kind.phrase
            : missed.map { "\($0.kind.phrase) (\($0.count))" }.joined(separator: ", ")
        return (["\(nothingToMoveHeadline(missed)): \(list)"] + waiting).joined(separator: "; ")
    }
}

private extension String {
    /// «Не удалось» → «не удалось»; название системы «macOS» остаётся как есть.
    var lowercasedFirst: String {
        guard let first, !hasPrefix("macOS") else { return self }
        return first.lowercased() + dropFirst()
    }
}
