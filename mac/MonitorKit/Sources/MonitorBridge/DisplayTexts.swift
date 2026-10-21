import Foundation
import MonitorCore
import MonitorDisplays
import MonitorFeatures

/// Тексты слоя экранов для окна: причины отказов и итоги действий человеческими словами (без имён функций и кодов,
/// кроме тех, что помогают разобраться в журнале).
enum DisplayTexts {
    /// Причина, по которой раскладку не удалось применить (подпись состояния «Раскладку не удалось применить»).
    static func reason(_ failure: ApplyFailure) -> String {
        switch failure {
        case .precondition(let message):
            return message
        case .planInvalid(let message):
            return "расстановка из профиля недопустима: \(message)"
        case .modeUnavailable(let slot, let wanted):
            return "у экрана «\(slot)» нет режима \(wanted.width)×\(wanted.height)"
        case .cg(let step, _):
            // Коды CoreGraphics человеку ничего не говорят (они есть в журнале): только что именно macOS не приняла.
            return cgText(step)
        case .mismatch(let message):
            return message
        case .overriddenByMacOS:
            return "macOS вернула свою раскладку"
        case .rateLimited:
            return "слишком много применений за короткое время — пауза"
        }
    }

    /// Итог «Применить сейчас» по тому, чем кончился цикл слоя.
    static func applyResult(_ end: DisplayLayerStatus) -> ActionResult {
        switch end {
        case .applied(let changed):
            return .done(count: changed, message: changed > 0 ? "Раскладка применена · \(screens(changed))" : "Раскладка применена")
        case .alreadyCorrect:
            return .nothingToDo
        case .noProfile:
            return .refused("Для этого набора экранов раскладка не запомнена")
        case .partial(let have, let want):
            return .refused("Набор неполный: подключено \(RussianText.screensOutOf(have, want))")
        case .failed(let failure):
            return .failed(reason(failure))
        case .suspended:
            return .failed("экраны уснули, попробуйте ещё раз")
        case .shadow, .idle, .assembling, .settling, .applying:
            return .failed("не дождалась ответа")
        }
    }

    /// Итог проверки записи.
    static func writeCheckResult(_ report: WriteCheckReport) -> ActionResult {
        let recreated = report.runtimeIDsChanged ? " Панель при этом пересоздавалась (сменился её номер в системе)." : ""
        switch report.outcome {
        case .works:
            return .done(message: "Запись раскладки работает: экраны сдвинулись, продержались и вернулись на место." + recreated)
        case .notApplied(let why):
            return .failed("система приняла запись, но экраны не сдвинулись: \(why)")
        case .overriddenBySystem:
            return .failed("macOS сразу вернула своё положение экранов — запись на этих панелях не держится")
        case .lostDuringHold:
            return .failed("экраны сдвинулись и какое-то время держались, но до конца проверки macOS вернула своё положение — запись на этих панелях не держится")
        case .failed(let failure):
            return .failed(reason(failure))
        case .revertFailed(let failure):
            return .failed("экраны не удалось вернуть на место (\(reason(failure))). Расставьте их в «Системных настройках → Мониторы» или выйдите из системы: запись была только на сеанс")
        }
    }

    // MARK: Разрешение

    /// Пока идёт смена разрешения, другие действия с раскладкой ждут.
    static let modeChangeBusy = "идёт смена разрешения — подождите несколько секунд и повторите"

    /// Итог «Поставить разрешение» словами для окна. Удача — без своего текста, если добавить нечего: окно само скажет «экран:
    /// разрешение · запомнено»; текст удачи — только добавка к этому (соседи переставлены, другой экран ещё не вернулся, macOS
    /// расставила по-своему). У неудачи — что случилось и что с раскладкой и экранами после отката, ровно как есть.
    static func modeResult(_ report: ModeChangeReport) -> ActionResult {
        let size = report.to.map { RussianText.size($0.width, $0.height) } ?? "это разрешение"
        switch report.outcome {
        case .applied:
            var notes: [String] = []
            if !report.moved.isEmpty { notes.append("соседние экраны переставлены вплотную") }
            if !report.othersMissing.isEmpty {
                let names = report.othersMissing.map { "«\($0)»" }.joined(separator: ", ")
                notes.append(report.othersMissing.count > 1
                    ? "экраны \(names) ещё не вернулись — раскладку для них программа поставит, когда они придут"
                    : "экран \(names) ещё не вернулся — раскладку для него программа поставит, когда он придёт")
            }
            return .done(count: 1 + report.moved.count, message: notes.isEmpty ? nil : notes.joined(separator: "; "))
        case .alreadyCurrent:
            return .nothingToDo
        case .positionsDiffer:
            return .done(count: 1, message: "macOS расставила экраны по-своему — «Вернуть» поставит их как запомнено")
        case .refused(let refusal):
            return .refused(refusalText(refusal))
        case .rejected(let stayed, let failure):
            let why = failure.map { ": \(reason($0))" } ?? ""
            // Записи не было (система отказала сразу, «режима нет»): панель и не спрашивали.
            guard report.wrote else { return .failed("разрешение \(size) не поставлено\(why) — \(afterRollback(report))") }
            let now = RussianText.size(stayed.width, stayed.height)
            return .failed("панель не приняла \(size)\(why) — на ней \(now), \(afterRollback(report))")
        case .revertedAfterAccept(let stayed):
            let now = RussianText.size(stayed.width, stayed.height)
            return .failed("панель приняла \(size), но через несколько секунд вернула \(now) — \(afterRollback(report))")
        case .displayLost:
            return .failed("экран пропал после смены разрешения и не вернулся — \(afterRollback(report))")
        case .asleep:
            let what = report.wrote
                ? "экраны уснули посреди смены — разрешение могло успеть поставиться"
                : "экраны уснули до записи — разрешение не поставлено"
            return .failed("\(what); \(afterRollback(report)), после пробуждения экраны сверятся с ней")
        }
    }

    /// Что стало с раскладкой в файле и с экранами после неудачной смены — только правда: вернуть не вышло — так и сказано.
    static func afterRollback(_ report: ModeChangeReport) -> String {
        guard report.rolledBack else {
            let why = report.rollbackProblem.map { ": \(storeProblem($0))" } ?? ""
            return "запомненную раскладку вернуть прежней не удалось\(why)"
        }
        guard report.screensRestored == false else { return "запомненная раскладка осталась прежней" }
        let why = report.restoreFailure.map { ": \(reason($0))" } ?? ""
        return "раскладка в файле возвращена прежней, а экраны — нет\(why); «Вернуть» поставит их как запомнено"
    }

    /// Отказ системы на шаге записи — словами, без кодов (`begin`, `mode:правая`, `origin:левая`, `origin:#22`, `complete`).
    static func cgText(_ step: String) -> String {
        switch step {
        case "begin": return "macOS не дала начать запись раскладки"
        case "complete": return "macOS не приняла запись раскладки"
        default:
            let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return "macOS не приняла запись раскладки" }
            let target = parts[1].hasPrefix("#") ? "" : " «\(parts[1])»"
            switch parts[0] {
            case "mode": return "macOS не приняла разрешение экрана\(target)"
            case "origin": return "macOS не приняла положение экрана\(target)"
            default: return "macOS не приняла запись раскладки"
            }
        }
    }

    /// Почему смену разрешения не начали — словами.
    static func refusalText(_ refusal: ModeChangeRefusal) -> String {
        switch refusal {
        case .stopped: "слой экранов остановлен"
        case .writeCheck: "идёт проверка записи — подождите, пока она закончится"
        case .busy: "экраны уже меняются по другому действию — подождите и повторите"
        case .settling: "экраны ещё меняются — подождите несколько секунд и повторите"
        case .asleep: "экраны спят"
        case .noProfile: "для этого набора экранов раскладка не запомнена — сначала «Запомнить»"
        case .incomplete(let have, let want): "набор неполный: подключено \(RussianText.screensOutOf(have, want))"
        case .notVerified(let failure): "раскладку набора не удалось подтвердить (\(reason(failure))) — сначала «Вернуть»"
        case .differs: "экраны стоят не так, как запомнено, — сначала «Вернуть» (или «Запомнить», если так и надо)"
        case .unknownSlot: "этого экрана нет в запомненной раскладке набора — сначала «Запомнить»"
        case .noSuchOption: "такого разрешения у экрана больше нет — откройте список заново"
        case .invalidLayout: "запомненная раскладка набора сама недопустима (экраны накладываются или стоят с зазором) — «Запомнить» её заново"
        case .noArrangement: "с этим разрешением экраны не встают вплотную без наложений — расставьте их в «Системных настройках → Мониторы»"
        case .store(let error): storeProblem(error)
        }
    }

    static func storeProblem(_ error: LayoutStore.StoreError) -> String {
        switch error {
        case .readOnly: "файл раскладок записан более новой версией программы"
        case .noDisplays: "нет активных экранов"
        case .unknownProfile: "такой раскладки нет"
        case .conflict: "раскладку набора только что изменило другое действие — повторите"
        case .io: "не удалось записать файл раскладок"
        }
    }

    private static func screens(_ count: Int) -> String {
        let n = abs(count) % 100
        let last = n % 10
        if n > 10 && n < 20 { return "\(count) экранов" }
        if last == 1 { return "\(count) экран" }
        if (2...4).contains(last) { return "\(count) экрана" }
        return "\(count) экранов"
    }
}
