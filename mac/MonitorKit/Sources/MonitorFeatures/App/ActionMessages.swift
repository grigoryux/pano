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
public enum Activity: Sendable, Hashable {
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
    /// Нажатие на капсулу расстановки: выбрать (если другая) и поставить всё, как в ней. Какая и как — `AppModel.applyingArrangement`.
    case applyingArrangement
    /// «Перенести» расстановки прежних мониторов (и, с серой капсулы, сразу включить одну).
    case carryingOver
    /// «Спрятать» второй вход монитора (до 20 с: видеоповтор, пока macOS его не примет).
    case hidingDuplicate
    /// «Показать» спрятанный второй вход.
    case showingDuplicate
    /// «Это другой монитор»: решение запоминается.
    case decidingDuplicate
    case settingMode
    case installingDisplayLink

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
        case .applyingArrangement: "Переключаю…"
        case .carryingOver: "Переношу…"
        case .hidingDuplicate: "Прячу…"
        case .showingDuplicate: "Показываю…"
        case .decidingDuplicate: "Запоминаю…"
        case .settingMode: "Меняю разрешение…"
        case .installingDisplayLink: "Скачиваю…"
        }
    }
}

/// Какую расстановку сейчас ставят нажатием на её капсулу (её капсула говорит, что идёт) и как.
public struct ArrangementApply: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// Другая расстановка: выбрать и поставить всё, как в ней.
        case switching
        /// Выбранная: то же, что «Вернуть».
        case reapplying
        /// Перенос с прежних мониторов (с серой капсулы — и сразу включить её копию).
        case carryingOver
    }

    /// Номер расстановки, чья капсула занята: при переносе — нажатая серая, а когда расстановки уже перенесены — выбранная копия.
    public var id: String
    public var kind: Kind

    public init(id: String, kind: Kind) {
        self.id = id
        self.kind = kind
    }

    /// Надпись занятой капсулы.
    public var title: String {
        switch kind {
        case .switching: "Переключаю…"
        case .reapplying: "Возвращаю…"
        case .carryingOver: "Переношу…"
        }
    }
}

/// Тексты итогов действий — коротко (владелец 22.10.2026): удача — два-три слова от лица программы («Запомнила», «Вернула на места»),
/// подробности — только у неудачи. Если служба прислала свой текст — берём его, иначе составляем обычную фразу.
enum ActionMessages {
    /// Итог «Запомнить как новую»: «Запомнила как новую — «Третья»».
    static func arrangementSaved(_ result: ActionResult, name: String) -> (text: String, tone: StatusTone) {
        switch result.kind {
        case .done: return ("Запомнила как новую — «\(name)»", .good)
        case .nothingToDo: return ("Окон нет — запоминать нечего", .neutral)
        case .refused: return ("Не запомнила — " + (result.message ?? "сейчас нельзя"), .attention)
        case .failed: return ("Не запомнила — " + (result.message ?? "не вышло"), .bad)
        }
    }

    /// Итог «Запустить DisplayLink Manager». Отказ службы уже говорит, что случилось и что делать — идёт как есть.
    static func displayLinkStarted(_ result: ActionResult) -> (text: String, tone: StatusTone) {
        switch result.kind {
        case .done: ("DisplayLink Manager запускается — монитор появится через несколько секунд", .good)
        case .nothingToDo: ("DisplayLink Manager уже работает", .neutral)
        case .refused, .failed: (result.message.map(StatusPresenter.capitalized) ?? "Не получилось запустить DisplayLink Manager", .bad)
        }
    }

    /// Итог «Установить» DisplayLink Manager: установщик открыт — дальше его шаги; не скачался — служба говорит, что сделала вместо
    /// (открыла страницу загрузок), и это идёт как есть.
    static func displayLinkInstall(_ result: ActionResult) -> (text: String, tone: StatusTone) {
        switch result.kind {
        case .done: ("Установщик DisplayLink Manager открыт — пройдите его шаги", .good)
        case .nothingToDo: ("DisplayLink Manager уже установлен", .neutral)
        case .refused: (result.message.map(StatusPresenter.capitalized) ?? "Не получилось скачать DisplayLink Manager", .attention)
        case .failed: (result.message.map(StatusPresenter.capitalized) ?? "Не получилось скачать DisplayLink Manager", .bad)
        }
    }

    /// Итог включения другой расстановки (выбрать и поставить окна): «Включила расстановку «Вторая»». Имя — со словом «расстановку»:
    /// имя от владельца по падежам не склонить («включила «Монтаж»» звучало бы криво).
    static func switched(_ report: WindowRestoreReport, name: String, autoRestore: Bool) -> (text: String, tone: StatusTone) {
        let head = "Включила расстановку «\(name)»"
        if let refusal = report.refusal { return (head + ", но окна не сдвинула: " + refusal.lowercasedFirst, .attention) }
        let windows = applyWindows(report, autoRestore: autoRestore)
        if windows.tone == .good || windows.tone == .neutral { return (head, .good) }
        return (head + ": " + windows.text.lowercasedFirst, windows.tone)
    }

    /// Итог нажатия на капсулу ДРУГОЙ расстановки по шагам «Вернуть» (`AppModel.restoreSteps`): мониторы не встали — выбор остаётся, окна
    /// не тронуты, и текст так и говорит («Включила расстановку «Вторая», но мониторы не встали: …»); окна не тронуты по другой причине —
    /// почему.
    static func switched(
        layout: ActionResult, windows: WindowRestoreReport?, windowsSkipped: String?, name: String, autoRestore: Bool
    ) -> (text: String, tone: StatusTone) {
        let head = "Включила расстановку «\(name)»"
        guard layout.isSuccess else { return (head + ", но мониторы не встали: " + monitorsReason(layout), layout.kind == .failed ? .bad : .attention) }
        guard let windows else {
            return (head + ", но окна не сдвинула: " + (windowsSkipped ?? "доступ к окнам ещё не проверен").lowercasedFirst, .attention)
        }
        return switched(windows, name: name, autoRestore: autoRestore)
    }

    /// Почему мониторы не встали — словами службы, без «Не вышло вернуть мониторы»: начало фразы уже сказано.
    private static func monitorsReason(_ layout: ActionResult) -> String {
        if let message = layout.message { return StatusPresenter.capitalized(message).lowercasedFirst }
        return layout.kind == .refused ? "сейчас нельзя" : "macOS не дала"
    }

    // MARK: Перенос расстановок с прежних мониторов

    /// Что перенесено: две — по именам («Первая» и «Вторая»), одна — «расстановку «Первая»», три и больше — числом («3 расстановки»).
    /// Имён нет (их не прочитали) — числом.
    static func carried(_ names: [String], count: Int? = nil) -> String {
        if names.count == 1 { return "расстановку «\(names[0])»" }
        if names.count == 2 { return RussianText.quotedNames(names) }
        return RussianText.arrangements(names.isEmpty ? count ?? 0 : names.count)
    }

    /// Итог «Перенести»: «Перенесла «Первая» и «Вторая»».
    static func carriedOver(names: [String], count: Int? = nil) -> (text: String, tone: StatusTone) {
        ("Перенесла " + carried(names, count: count), .good)
    }

    /// «Перенести» не вышло: «Не перенесла — у этих мониторов уже есть свои расстановки».
    static func notCarriedOver(_ result: ActionResult) -> (text: String, tone: StatusTone) {
        switch result.kind {
        case .done, .nothingToDo: ("Переносить нечего", .neutral)
        case .refused: ("Не перенесла — " + (result.message?.lowercasedFirst ?? "сейчас нельзя"), .attention)
        case .failed: ("Не перенесла — " + (result.message?.lowercasedFirst ?? "не вышло"), .bad)
        }
    }

    /// Итог серой капсулы — перенести и сразу включить её: «Перенесла и включила «Вторая»». Расстановки перенесены в любом случае;
    /// мониторы не встали или окна не тронуты — так и сказано.
    static func carriedOverAndApplied(
        name: String, layout: ActionResult, windows: WindowRestoreReport?, windowsSkipped: String?, autoRestore: Bool
    ) -> (text: String, tone: StatusTone) {
        guard layout.isSuccess else { return ("Перенесла, но мониторы не встали: " + monitorsReason(layout), layout.kind == .failed ? .bad : .attention) }
        guard let windows else {
            return ("Перенесла, а окна не сдвинула: " + (windowsSkipped ?? "доступ к окнам ещё не проверен").lowercasedFirst, .attention)
        }
        if let refusal = windows.refusal { return ("Перенесла, а окна не сдвинула: " + refusal.lowercasedFirst, .attention) }
        let head = "Перенесла и включила «\(name)»"
        let moved = applyWindows(windows, autoRestore: autoRestore)
        if moved.tone == .good || moved.tone == .neutral { return (head, .good) }
        return (head + ": " + moved.text.lowercasedFirst, moved.tone)
    }

    /// Итог «Запомнить», когда у прежних мониторов есть расстановки: мониторы, перенос, затем окна сейчас — новой расстановкой
    /// («Запомнила и перенесла «Первая» и «Вторая»»). Окна сейчас не запомнились — главное в начале.
    static func rememberedCarryingOver(names: [String], windows: ActionResult?, permission: PermissionState) -> (text: String, tone: StatusTone) {
        let carried = carried(names)
        guard let windows else {
            let reason = permission == .granted ? "" : ": нужен доступ"
            return ("Запомнила мониторы и перенесла \(carried), а окна — нет\(reason)", .attention)
        }
        guard windows.isSuccess else {
            let reason = windows.message.map { ": " + StatusPresenter.capitalized($0).lowercasedFirst } ?? ""
            return ("Запомнила мониторы и перенесла \(carried), а окна — нет\(reason)", .attention)
        }
        return ("Запомнила и перенесла \(carried)", .good)
    }

    /// «Запомнить» запомнило мониторы, а расстановки прежних мониторов не перенеслись: окна тогда не запоминаются (иначе перенос был бы
    /// уже невозможен) — следующее «Запомнить» или «Перенести» повторит.
    static func rememberedWithoutCarryOver(_ adoption: ActionResult) -> (text: String, tone: StatusTone) {
        let reason = adoption.message.map { ": " + StatusPresenter.capitalized($0).lowercasedFirst } ?? ""
        return ("Запомнила мониторы, а расстановки не перенесла" + reason, adoption.kind == .failed ? .bad : .attention)
    }

    // MARK: Второй вход монитора

    /// Итог «Спрятать»: «Спрятала второй вход».
    static func duplicateHidden(_ result: ActionResult) -> (text: String, tone: StatusTone) {
        duplicateResult(result, done: "Спрятала второй вход", nothing: "Второй вход уже спрятан", failed: "Не спрятала", verb: "спрятал")
    }

    /// Итог «Показать»: «Показала второй вход».
    static func duplicateShown(_ result: ActionResult) -> (text: String, tone: StatusTone) {
        duplicateResult(result, done: "Показала второй вход", nothing: "Второй вход уже показан", failed: "Не показала", verb: "показал")
    }

    /// Итог «Это другой монитор»: «Запомнила: это другой монитор».
    static func duplicateDistinct(_ result: ActionResult) -> (text: String, tone: StatusTone) {
        duplicateResult(result, done: "Запомнила: это другой монитор", nothing: "Запомнила: это другой монитор", failed: "Не запомнила", verb: "запомнил")
    }

    /// Отказ словами службы: если служба сама говорит, что сделала («macOS не спрятала второй вход — повторите», «спрятала, но не
    /// запомнила: …»), — как есть, иначе «Не спрятала — мониторы ещё меняются…».
    private static func duplicateResult(
        _ result: ActionResult, done: String, nothing: String, failed: String, verb: String
    ) -> (text: String, tone: StatusTone) {
        let tone: StatusTone
        switch result.kind {
        case .done: return (done, .good)
        case .nothingToDo: return (nothing, .neutral)
        case .refused: tone = .attention
        case .failed: tone = .bad
        }
        guard let message = result.message else { return (failed, tone) }
        if message.contains(verb) { return (StatusPresenter.capitalized(message), tone) }
        return (failed + " — " + message.lowercasedFirst, tone)
    }

    /// Итог смены разрешения: «TriFold-L: 2560×1600» (и добавка службы, если есть: «соседние мониторы переставлены вплотную»).
    static func modeSet(_ result: ActionResult, screen: String, option: DisplayModeOption?) -> (text: String, tone: StatusTone) {
        let size = option.map { RussianText.size($0.width, $0.height) } ?? "новое разрешение"
        switch result.kind {
        case .done: return ("\(screen): \(size)" + (result.message.map { " · " + $0 } ?? ""), .good)
        case .nothingToDo: return ("\(screen): уже \(size)", .neutral)
        case .refused: return ("\(screen): не поменяла — " + (result.message ?? "сейчас нельзя"), .attention)
        case .failed: return ("\(screen): не поменяла — " + (result.message ?? "не вышло"), .bad)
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
        case (.layout, .done): return ("Запомнила мониторы", tone)
        case (.layout, .nothingToDo): return ("Мониторы не менялись", tone)
        case (.layout, .refused): return ("Мониторы сейчас не запомнить", tone)
        case (.windows, .done): return ("Запомнила окна", tone)
        case (.windows, .nothingToDo): return ("Окна не менялись", tone)
        case (.windows, .refused): return ("Окна сейчас не запомнить", tone)
        case (.undo, .done): return ("Отменила", tone)
        case (.undo, .nothingToDo): return ("Отменять нечего", tone)
        case (.undo, .refused): return ("Сейчас не отменить", tone)
        case (.profile, .done): return ("Удалила набор мониторов", tone)
        case (.profile, .nothingToDo): return ("Такого набора уже нет", tone)
        case (.profile, .refused): return ("Набор сейчас не удалить", tone)
        case (.arrangement, .done): return ("Готово", tone)
        case (.arrangement, .nothingToDo): return ("Менять нечего", tone)
        case (.arrangement, .refused): return ("Сейчас не получится", tone)
        case (_, .failed):
            let reason = result.message.map { ": \($0)" } ?? ""
            switch subject {
            case .layout: return ("Не вышло запомнить мониторы\(reason)", tone)
            case .windows: return ("Не вышло с окнами\(reason)", tone)
            case .undo: return ("Не вышло отменить\(reason)", tone)
            case .profile: return ("Не вышло удалить набор\(reason)", tone)
            case .arrangement: return ("Не вышло с расстановкой\(reason)", tone)
            }
        }
    }

    /// Итог «Запомнить»: мониторы и окна одним словом — «Запомнила». Окна не запомнились — главное в начале: «Запомнила мониторы, а
    /// окна — нет: …».
    static func remembered(layout: ActionResult, windows: ActionResult?, permission: PermissionState) -> (text: String, tone: StatusTone) {
        guard layout.isSuccess else { return text(for: layout, subject: .layout) }
        guard let windows else {
            // Окна не запоминались: нет права (самое частое) — сказать прямо, чтобы владелец знал, что окна не запомнены.
            return (permission == .granted ? "Запомнила мониторы, а окна — нет" : "Запомнила мониторы, а окна — нет: нужен доступ", .attention)
        }
        switch windows.kind {
        case .done, .nothingToDo:
            return ("Запомнила", .good)
        case .refused, .failed:
            let reason = windows.message.map { ": " + StatusPresenter.capitalized($0).lowercasedFirst } ?? ""
            return ("Запомнила мониторы, а окна — нет" + reason, .attention)
        }
    }

    /// Итог «Вернуть»: удача — «Вернула на места». Не получилось — сначала что именно («Вернула мониторы, а окна — нет: …»), потом почему.
    /// - Parameter windowsSkipped: почему окон не коснулись (нет права, окна не записаны, мониторы ещё меняются) — тогда «Всё уже на месте»
    ///   было бы неправдой.
    /// - Parameter autoRestore: «Возвращать после сна» — от него зависит, что сказано про окна неоткрытых столов.
    static func restored(
        layout: ActionResult, windows: WindowRestoreReport?, windowsSkipped: String? = nil, autoRestore: Bool = false
    ) -> (text: String, tone: StatusTone) {
        // Мониторы на места не встали — окна не трогали (они привязаны к мониторам): итог — как у «Вернуть только мониторы».
        guard layout.isSuccess else { return applyLayout(layout) }
        let monitorsMoved = layout.kind == .done
        guard let windows else {
            if let skipped = windowsSkipped {
                let head = monitorsMoved ? "Вернула мониторы" : "Мониторы на местах"
                return (head + ", а окна не тронула: " + skipped.lowercasedFirst, .attention)
            }
            return monitorsMoved ? ("Вернула мониторы", .good) : ("Всё уже на месте", .neutral)
        }
        if let refusal = windows.refusal {
            return monitorsMoved
                ? ("Вернула мониторы, а окна — нет: " + refusal.lowercasedFirst, .attention)
                : (StatusPresenter.capitalized(refusal), .attention)
        }
        let windowsMessage = applyWindows(windows, autoRestore: autoRestore)
        if windows.planned == 0, !monitorsMoved { return windowsMessage }
        if windows.moved >= windows.planned, windows.reasons.isEmpty {
            return (windows.planned > 0 ? "Вернула на места" : "Вернула мониторы", .good)
        }
        let parts = (monitorsMoved ? ["мониторы на местах"] : []) + [windowsMessage.text.lowercasedFirst]
        return ("Вернула не всё: " + parts.joined(separator: "; "), .attention)
    }

    /// Итог проверки мониторов. Работает — зелёное; отказ или «не держится» — красное: владельцу это нужно прочитать. Провал — с
    /// приставкой «Проверка мониторов:», чтобы в строке последнего действия было видно, о чём речь; если сам итог уже говорит о
    /// проверке, приставка его только удлинила бы.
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
        case .failed: return "Не вышло"
        }
    }

    /// Итог «Вернуть только мониторы» (и у «Вернуть», когда мониторы не встали).
    static func applyLayout(_ result: ActionResult) -> (text: String, tone: StatusTone) {
        switch result.kind {
        case .done: (result.message.map(StatusPresenter.capitalized) ?? "Вернула мониторы", .good)
        case .nothingToDo: (result.message.map(StatusPresenter.capitalized) ?? "Мониторы уже на местах", .neutral)
        case .refused: (result.message.map(StatusPresenter.capitalized) ?? "Мониторы сейчас не вернуть", .attention)
        case .failed: ("Не вышло вернуть мониторы" + (result.message.map { ": \($0)" } ?? ""), .bad)
        }
    }

    /// Итог «Вернуть только окна»: настоящий или сухой прогон.
    ///
    /// «Окна на местах» говорится только когда причин нет: сдвигать нечего, а часть окон не нашлась — это не «на местах»
    /// (программа закрыта, окно на другом столе), и владелец должен узнать, что до этих окон программа не дотянулась.
    static func applyWindows(_ report: WindowRestoreReport, autoRestore: Bool = false) -> (text: String, tone: StatusTone) {
        if let refusal = report.refusal { return (StatusPresenter.capitalized(refusal), .attention) }
        let missed = report.reasons.filter { $0.count > 0 }
        if report.dryRun {
            if report.planned > 0 { return ("Сдвину \(RussianText.windows(report.planned))", .progress) }
            return missed.isEmpty ? ("Окна на местах", .neutral) : (nothingToMove(missed, autoRestore: autoRestore), .attention)
        }
        if report.planned == 0 {
            return missed.isEmpty ? ("Окна на местах", .neutral) : (nothingToMove(missed, autoRestore: autoRestore), .attention)
        }
        if report.moved >= report.planned && report.reasons.isEmpty {
            return ("Вернула \(RussianText.windows(report.moved))", .good)
        }
        return ("Вернула \(RussianText.windows(report.moved)) из \(report.planned)", .attention)
    }

    /// «Не нашла 3 окна» — начало фразы, когда двигать нечего, а часть окон не нашлась. Окна известного неоткрытого стола найдены — в
    /// «не нашла» они не идут (только они — «Сдвигать нечего»: ждут свой стол).
    static func nothingToMoveHeadline(_ reasons: [PartialReason]) -> String {
        let total = reasons.filter { $0.count > 0 && !$0.isWaitingForDesktop }.reduce(0) { $0 + $1.count }
        return total > 0 ? "Не нашла \(RussianText.windows(total))" : "Сдвигать нечего"
    }

    /// То же одной строкой с причинами: «Не нашла 3 окна: программа закрыта (2), на другом столе (1)». Причина одна — без числа, оно уже
    /// стоит в начале фразы. Окна неоткрытых столов — по столу и с тем, что делать: «…; 2 окна ждут стол 2 на левой: встанут, когда
    /// откроете» (по одной причине на стол, поэтому «на другом столе» не повторяется).
    static func nothingToMove(_ reasons: [PartialReason], autoRestore: Bool = false) -> String {
        let reasons = reasons.filter { $0.count > 0 }
        let missed = reasons.filter { !$0.isWaitingForDesktop }
        let waiting = reasons.filter(\.isWaitingForDesktop).map { $0.text(autoRestore: autoRestore) }
        guard !missed.isEmpty else {
            return waiting.isEmpty ? "Окна на местах" : StatusPresenter.capitalized(waiting.joined(separator: "; "))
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
