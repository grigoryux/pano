import Foundation
import MonitorCore
import MonitorDisplays
import MonitorFeatures

/// Тексты слоя экранов для окна: причины отказов и итоги действий человеческими словами — без имён функций, кодов и координат
/// (они остаются в журнале). Устройство — «монитор» (встроенный — «экран ноутбука»), положение мониторов — «положение», не «раскладка».
enum DisplayTexts {
    /// Причина, по которой мониторы не встали на места (подпись состояния «Не получилось поставить мониторы на места»).
    static func reason(_ failure: ApplyFailure) -> String {
        switch failure {
        case .precondition(let message):
            return layerPhrase(message)
        case .planInvalid:
            // Подробность («#22 и #23 перекрываются», «(0, 0)») человеку ничего не скажет: она в журнале.
            return "в запомненном положении мониторы накладываются или стоят с зазором — нажмите «Запомнить» заново"
        case .modeUnavailable(let slot, let wanted):
            return "у \(RussianText.ofMonitor(slot)) нет разрешения \(RussianText.size(wanted.width, wanted.height))"
        case .cg(let step, _):
            // Коды CoreGraphics человеку ничего не говорят (они есть в журнале): только что именно macOS не приняла.
            return cgText(step)
        case .mismatch(let message):
            return layerPhrase(message)
        case .overriddenByMacOS:
            return "macOS вернула своё положение мониторов"
        case .rateLimited:
            return "слишком много попыток подряд — PANO сделала паузу"
        }
    }

    /// Строки, которые слой экранов кладёт в отказ сам (`precondition`, `mismatch`), — словами окна. Незнакомая строка идёт как есть.
    static func layerPhrase(_ message: String) -> String {
        switch message {
        case "координатор остановлен": return "PANO не следит за мониторами — перезапустите её"
        case "идёт проверка записи": return "идёт проверка мониторов — подождите, пока она закончится"
        case "проверка уже идёт": return "проверка мониторов уже идёт"
        case "идёт смена разрешения": return modeChangeBusy
        case HideRefusal.busyReason: return duplicateBusy
        case "нет профиля": return "положение мониторов не запомнено"
        case "ни одного экрана профиля нет на месте": return "ни одного монитора этого набора нет на месте"
        case "не все экраны набора на месте": return "не все мониторы набора на месте"
        case "экраны встали не так, как были": return "мониторы встали не так, как были"
        case "после возврата положения не такие, как были": return "мониторы встали не так, как были"
        default:
            // «нет экранов: правая, левая» (план), «нет экранов «левая» и «средняя» среди активных», «нет экрана «правая» среди
            // активных» (проверка мониторов).
            let inactive = " среди активных"
            if message.hasPrefix("нет экранов: ") { return "не подключены: " + message.dropFirst("нет экранов: ".count) }
            if message.hasPrefix("нет экранов «"), message.hasSuffix(inactive) {
                return "не подключены мониторы " + message.dropFirst("нет экранов ".count).dropLast(inactive.count)
            }
            if message.hasPrefix("нет экрана «"), message.hasSuffix(inactive) {
                return "не подключён монитор " + message.dropFirst("нет экрана ".count).dropLast(inactive.count)
            }
            return message
        }
    }

    /// Итог «Поставить мониторы на места» по тому, чем кончился цикл слоя.
    static func applyResult(_ end: DisplayLayerStatus) -> ActionResult {
        switch end {
        case .applied(let changed):
            return .done(
                count: changed,
                message: changed > 0 ? "Мониторы поставлены на места · \(RussianText.monitors(changed))" : "Мониторы поставлены на места")
        case .alreadyCorrect:
            return .nothingToDo
        case .noProfile:
            return .refused("Положение мониторов не запомнено")
        case .partial(let have, let want):
            return .refused("Набор неполный: подключено \(RussianText.monitorsOutOf(have, want))")
        case .failed(let failure):
            return .failed(reason(failure))
        case .suspended:
            return .failed("мониторы уснули — повторите")
        case .shadow, .idle, .assembling, .settling, .applying:
            return .failed("не дождалась ответа")
        }
    }

    /// Итог проверки мониторов. Мониторы не вернулись на места — два предложения, что случилось и что делать (без кодов и «сеанса»).
    static func writeCheckResult(_ report: WriteCheckReport) -> ActionResult {
        let recreated = report.runtimeIDsChanged ? " Монитор при этом переподключался." : ""
        switch report.outcome {
        case .works:
            return .done(message: "Мониторы держат положение: сдвинулись, продержались и вернулись на места." + recreated)
        case .notApplied:
            // Подробность слоя («номера экранов сменились») — в журнале; здесь — по факту: переподключался ли монитор.
            return .failed(report.runtimeIDsChanged
                ? "монитор переподключился посреди проверки — положение не проверить, повторите"
                : "macOS приняла новое положение, но мониторы не сдвинулись")
        case .overriddenBySystem:
            return .failed("macOS сразу вернула мониторы на прежние места — их положение не держится")
        case .lostDuringHold:
            return .failed("мониторы сдвинулись, но до конца проверки macOS вернула их на прежние места — положение не держится")
        case .failed(let failure):
            return .failed(reason(failure))
        case .revertFailed:
            return .failed(
                "мониторы не вернулись на места после проверки. Поставьте их в «Системных настройках → Мониторы» или выйдите из системы и войдите снова")
        }
    }

    // MARK: Разрешение

    /// Пока идёт смена разрешения, другие действия с мониторами ждут.
    static let modeChangeBusy = "идёт смена разрешения — повторите через несколько секунд"

    /// Итог «Поставить разрешение» словами для окна. Удача — без своего текста, если добавить нечего: окно само скажет «монитор:
    /// разрешение · запомнено»; текст удачи — только добавка к этому (соседи переставлены, другой монитор ещё не вернулся, macOS
    /// расставила по-своему). У неудачи — что случилось и что с запомненным положением и мониторами после отката, ровно как есть.
    static func modeResult(_ report: ModeChangeReport) -> ActionResult {
        let size = report.to.map { RussianText.size($0.width, $0.height) } ?? "это разрешение"
        switch report.outcome {
        case .applied:
            var notes: [String] = []
            if !report.moved.isEmpty { notes.append("соседние мониторы переставлены вплотную") }
            if !report.othersMissing.isEmpty {
                let names = report.othersMissing.map { "«\($0)»" }.joined(separator: ", ")
                notes.append(report.othersMissing.count > 1
                    ? "мониторы \(names) ещё не вернулись — PANO поставит их на места, когда они подключатся"
                    : "монитор \(names) ещё не вернулся — PANO поставит его на место, когда он подключится")
            }
            return .done(count: 1 + report.moved.count, message: notes.isEmpty ? nil : notes.joined(separator: "; "))
        case .alreadyCurrent:
            return .nothingToDo
        case .positionsDiffer:
            return .done(count: 1, message: "macOS расставила мониторы по-своему — «Вернуть» поставит их как запомнено")
        case .refused(let refusal):
            return .refused(refusalText(refusal))
        case .rejected(let stayed, let failure):
            let why = failure.map { ": \(reason($0))" } ?? ""
            // Записи не было (система отказала сразу, «режима нет»): монитор и не спрашивали.
            guard report.wrote else { return .failed("разрешение \(size) не поставлено\(why) — \(afterRollback(report))") }
            let now = RussianText.size(stayed.width, stayed.height)
            return .failed("монитор не принял \(size)\(why) — на нём \(now), \(afterRollback(report))")
        case .revertedAfterAccept(let stayed):
            let now = RussianText.size(stayed.width, stayed.height)
            return .failed("монитор принял \(size), но через несколько секунд вернул \(now) — \(afterRollback(report))")
        case .displayLost:
            return .failed("монитор пропал после смены разрешения и не вернулся — \(afterRollback(report))")
        case .asleep:
            let what = report.wrote
                ? "мониторы уснули посреди смены — разрешение могло успеть поставиться"
                : "мониторы уснули до смены — разрешение не поставлено"
            return .failed("\(what); \(afterRollback(report)), после пробуждения PANO сверит с ним мониторы")
        }
    }

    /// Что стало с запомненным положением и с мониторами после неудачной смены — только правда: вернуть не вышло — так и сказано.
    static func afterRollback(_ report: ModeChangeReport) -> String {
        guard report.rolledBack else {
            let why = report.rollbackProblem.map { ": \(storeProblem($0))" } ?? ""
            return "запомненное положение мониторов вернуть прежним не удалось\(why)"
        }
        guard report.screensRestored == false else { return "запомненное положение мониторов осталось прежним" }
        let why = report.restoreFailure.map { ": \(reason($0))" } ?? ""
        return "запомненное положение прежнее, а мониторы остались как есть\(why); «Вернуть» поставит их на места"
    }

    /// Отказ системы на шаге записи — словами, без кодов (`begin`, `mirror:средняя`, `mode:правая`, `origin:левая`, `origin:#22`,
    /// `complete`).
    static func cgText(_ step: String) -> String {
        switch step {
        case "begin": return "macOS не дала переставить мониторы"
        case "complete": return "macOS не приняла новое положение мониторов"
        default:
            let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return "macOS не приняла новое положение мониторов" }
            // `#22` — номер монитора в системе: человеку он ничего не скажет.
            let target = parts[1].hasPrefix("#") ? nil : SlotID(parts[1])
            switch parts[0] {
            case "mirror": return "macOS не спрятала второй вход"
            case "mode": return target.map { "macOS не приняла разрешение \(RussianText.ofMonitor($0))" } ?? "macOS не приняла разрешение монитора"
            case "origin": return target.map { "macOS не приняла положение \(RussianText.ofMonitor($0))" } ?? "macOS не приняла положение монитора"
            default: return "macOS не приняла новое положение мониторов"
            }
        }
    }

    // MARK: Второй вход

    /// Пока PANO прячет или показывает второй вход монитора, другие действия с мониторами ждут.
    static let duplicateBusy = "PANO занята вторым входом монитора — повторите через несколько секунд"

    /// «Запомнить», пока владелец не решил про второй вход монитора `name`.
    static func duplicateUndecided(_ name: String) -> String { "Сначала решите про второй вход \(name)" }

    /// «Спрятать» или «Это другой монитор» у плитки, которая не второй вход (окно не успело обновиться).
    static let notADuplicate = "это не второй вход монитора"

    /// «Показать» у монитора без спрятанного второго входа.
    static let nothingHidden = "у этого монитора нет спрятанного второго входа"

    /// Итог «Спрятать» («Показать»). Удача — без своего текста: его скажет окно («Спрятала второй вход»); «и так спрятан» — «менять
    /// нечего». У неудачи — что случилось; решение тогда не запомнено, и вопрос останется.
    static func hideResult(_ report: HideReport) -> ActionResult {
        switch report.outcome {
        case .hidden, .shown:
            return .done(count: 1)
        case .alreadyHidden, .alreadyShown:
            return .nothingToDo
        case .refused(let refusal):
            return .refused(hideRefusalText(refusal))
        case .failed(let failure):
            return .failed(report.show ? "macOS не показала второй вход" : reason(failure))
        case .notApplied:
            return .failed(report.show ? "macOS не показала второй вход — повторите" : "macOS не спрятала второй вход — повторите")
        case .notRemembered(let error):
            return .failed("\(report.show ? "показала" : "спрятала"), но не запомнила: \(storeProblem(error))")
        case .asleep:
            return .failed("мониторы уснули — повторите")
        }
    }

    /// Почему «Спрятать» («Показать») не начали — словами.
    static func hideRefusalText(_ refusal: HideRefusal) -> String {
        switch refusal {
        case .stopped: "PANO не следит за мониторами — перезапустите её"
        case .writeCheck: "идёт проверка мониторов — подождите, пока она закончится"
        case .busy: "мониторы уже переставляются — подождите и повторите"
        case .settling: "мониторы ещё меняются — повторите через несколько секунд"
        case .asleep: "мониторы спят"
        case .readOnly: storeProblem(.readOnly)
        case .displaysGone: "второго входа или самого монитора сейчас нет — повторите, когда оба подключатся"
        }
    }

    /// Почему смену разрешения не начали — словами.
    static func refusalText(_ refusal: ModeChangeRefusal) -> String {
        switch refusal {
        case .stopped: "PANO не следит за мониторами — перезапустите её"
        case .writeCheck: "идёт проверка мониторов — подождите, пока она закончится"
        case .busy: "мониторы уже переставляются — подождите и повторите"
        case .settling: "мониторы ещё меняются — повторите через несколько секунд"
        case .asleep: "мониторы спят"
        case .noProfile: "положение мониторов не запомнено — сначала «Запомнить»"
        case .incomplete(let have, let want): "набор неполный: подключено \(RussianText.monitorsOutOf(have, want))"
        case .notVerified(let failure): "мониторы не встали на места: \(reason(failure)) — сначала «Вернуть»"
        case .differs: "мониторы стоят не так, как запомнено, — сначала «Вернуть» или «Запомнить», если так и надо"
        case .unknownSlot: "этот монитор не запомнен в наборе — сначала «Запомнить»"
        case .noSuchOption: "такого разрешения у монитора больше нет — откройте список заново"
        case .invalidLayout: "в запомненном положении мониторы накладываются или стоят с зазором — нажмите «Запомнить» заново"
        case .noArrangement: "с этим разрешением мониторы не встают вплотную — поставьте их в «Системных настройках → Мониторы»"
        case .store(let error): storeProblem(error)
        }
    }

    static func storeProblem(_ error: LayoutStore.StoreError) -> String {
        switch error {
        case .readOnly: "файл с положением мониторов записан более новой версией PANO"
        case .noDisplays: "нет включённых мониторов"
        case .unknownProfile: "такого набора мониторов нет"
        case .conflict: "положение мониторов только что изменило другое действие — повторите"
        case .io: "не удалось записать файл с положением мониторов"
        case .slotCollision(let slot): "два монитора претендуют на место «\(slot.rawValue)» — отключите лишний и нажмите «Запомнить»"
        }
    }
}
