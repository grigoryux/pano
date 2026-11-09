import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Панель «Настройки» — единственная правая панель окна (сцены `Settings` нет). Сверху — «Доступ к окнам» (бывшая панель «Права»: выдан /
// не выдан и «Выдать доступ…» / сброшен после обновления и «Открыть настройки»; «Проверить» — только когда доступа нет), затем два
// переключателя, которые нужны всем: «Возвращать после сна» и запуск при входе (macOS ждёт разрешения — кнопка «Открыть «Объекты
// входа»»), спрятанный второй вход монитора — «Показать», скорость курсора, «Стекло окна», «Запомненные мониторы» (бывшие «Наборы
// мониторов»: понятное имя, подключены ли сейчас, сколько профилей; «Забыть» с вопросом в строке — только у неподключённых). Всё
// остальное (отдельные шаги, проверка мониторов, паузы ожидания) спрятано под «Дополнительно»: открывать это нужно редко.
// Переключатель, ползунок и списки — системные (`PanoSwitchStyle`, `PanoSlider`, `PanoPopUp`: на листе вместо них рисованные копии),
// кнопки — системные.
// ═══════════════════════════════════════════════════════════════════════════════

struct SettingsPane: View {
    let model: AppModel
    @Environment(\.timeZone) private var timeZone

    var body: some View {
        PaneContainer(title: "Настройки") {
            section("Доступ") {
                RowGroup {
                    accessRow
                }
            }
            RowGroup {
                toggleRow(
                    title: AutoRestoreSwitch.title,
                    subtitle: AutoRestoreSwitch.subtitle,
                    isOn: Binding(get: { model.settings.autoRestore }, set: { model.perform(.setAutoRestore($0)) }),
                    testID: "settings.autoRestore",
                    enabled: model.availability.autoRestore
                )
                GroupDivider(inset: 14)
                toggleRow(
                    title: "Запускать при входе в Mac",
                    subtitle: "PANO включится сама — окно не откроется.",
                    isOn: Binding(get: { model.login.enabled }, set: { model.setLoginItem($0) }),
                    testID: "settings.loginItem"
                )
            }
            if !model.availability.autoRestore {
                HintLine(text: ActionHints.autoRestoreUnavailable, symbol: "info.circle")
            }
            if model.login.needsApproval {
                loginApproval
            } else if let problem = model.login.problem {
                HintLine(text: problem, symbol: "exclamationmark.triangle.fill", tone: Palette.orange)
            }

            if model.canvas.displayLink?.installed == true {
                RowGroup {
                    displayLinkIconRow
                }
            }

            let hidden = model.hiddenDuplicateOriginals
            if !hidden.isEmpty {
                RowGroup {
                    ForEach(Array(hidden.enumerated()), id: \.element.slot) { index, monitor in
                        if index > 0 { GroupDivider(inset: 14) }
                        hiddenDuplicateRow(monitor)
                    }
                }
            }

            RowGroup {
                PointerSpeedRow(model: model)
            }

            RowGroup {
                glassRow
            }

            let remembered = model.rememberedMonitors
            if !remembered.isEmpty {
                section("Запомненные мониторы") {
                    RowGroup {
                        ForEach(Array(remembered.enumerated()), id: \.element.id) { index, row in
                            if index > 0 { GroupDivider(inset: 14) }
                            rememberedRow(row)
                        }
                    }
                }
            }

            RowGroup {
                FoldRow(
                    title: "Дополнительно",
                    subtitle: "Для проверки и тонкой настройки",
                    isOpen: Binding(get: { model.settingsAdvancedOpen }, set: { model.settingsAdvancedOpen = $0 })
                )
                .registerFrame("settings.advanced")
            }
            if model.settingsAdvancedOpen {
                advancedBlock
            }

            if let version = model.versionText {
                HStack {
                    Text("Версия")
                        .font(Typo.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(version)
                        .font(Typo.number(12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            }
        }
    }

    /// macOS ждёт, пока владелец разрешит запуск при входе в «Системных настройках»: вместо пути словами — кнопка, которая открывает
    /// нужный раздел (по нажатию; PANO фокус не берёт). Разрешили — строка уходит сама.
    private var loginApproval: some View {
        VStack(alignment: .leading, spacing: 8) {
            HintLine(text: "Осталось включить \(model.appName) в «Объектах входа».", symbol: "exclamationmark.triangle.fill", tone: Palette.orange)
            Button("Открыть «Объекты входа»") { model.openLoginItemsSettings() }
                .buttonStyle(.bordered)
                .help("Открыть «Системные настройки → Основные → Объекты входа»")
                .registerFrame("settings.loginItems.open")
        }
    }

    /// Значок DisplayLink Manager в строке меню: убрать его можно только в «Системных настройках → Строка меню» (у самого DisplayLink
    /// Manager такой настройки нет, а за другую программу её не переключить) — кнопка открывает нужный раздел, остаётся один переключатель.
    /// Сам DisplayLink Manager при этом продолжает работать: без него монитор через DisplayLink погас бы.
    private var displayLinkIconRow: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Значок DisplayLink Manager")
                    .font(Typo.row)
                Text("Можно убрать из строки меню — DisplayLink продолжит работать.")
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Убрать…") { model.perform(.openMenuBarSettings) }
                .buttonStyle(.bordered)
                .fixedSize()
                .help("Откроется «Строка меню» в «Системных настройках»: выключите там DisplayLink Manager")
                .registerFrame("settings.displayLinkIcon")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    /// Второй вход монитора спрятан по решению владельца («Спрятать»): одна строка и «Показать» — снова отдельным монитором, больше не
    /// прятать. Только здесь: на странице и в шапке спрятанного второго входа нет.
    private func hiddenDuplicateRow(_ monitor: CanvasMonitor) -> some View {
        let busy = model.activity == .showingDuplicate
        return HStack(alignment: .center, spacing: 12) {
            Text("Второй вход \(monitor.name) спрятан")
                .font(Typo.row)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(busy ? Activity.showingDuplicate.title : "Показать") { model.perform(.showDuplicate(monitor.slot)) }
                .buttonStyle(.bordered)
                .fixedSize()
                .disabled(model.activity != nil || !model.availability.decideDuplicate)
                .help("Снова показать его отдельным монитором — PANO больше не будет его прятать")
                .registerFrame("settings.duplicate.show.\(monitor.slot.rawValue)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .accessibilityElement(children: .contain)
    }

    // MARK: Доступ к окнам

    /// «Доступ к окнам»: слово состояния справа (выдан — зелёной галочкой), пояснение — только когда доступа нет, кнопки под ним. Системный
    /// запрос показывает только «Выдать доступ…»; «Проверить» перепроверяет тихо.
    private var accessRow: some View {
        let row = model.checklist.first ?? PermissionChecklist.rows(for: model.permission, appName: model.appName)[0]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(row.title)
                    .font(Typo.row)
                    .lineLimit(1)
                Spacer(minLength: 8)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    accessMark(row.mark)
                    Text(row.value)
                        .font(Typo.caption.weight(.semibold))
                        .foregroundStyle(accessStyle(row.mark))
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .registerFrame("settings.access.value")
            }
            if !row.detail.isEmpty {
                Text(row.detail)
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !row.actions.isEmpty {
                HStack(spacing: 8) {
                    ForEach(row.actions, id: \.self) { action in
                        accessButton(action, primary: action == row.primary)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .accessibilityElement(children: .contain)
        .registerFrame("settings.access")
    }

    @ViewBuilder
    private func accessButton(_ action: PermissionAction, primary: Bool) -> some View {
        let button = Button(action.title) { model.perform(action.command) }
            .fixedSize()
            .registerFrame("permission.\(action.command.testName)")
        if primary {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    private func accessMark(_ mark: PermissionRow.Mark) -> some View {
        switch mark {
        case .granted:
            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.green)
        case .missing, .earlierBuild:
            Image(systemName: "exclamationmark.circle.fill").font(Typo.caption).foregroundStyle(Palette.orange)
        case .checking, .notNeeded:
            EmptyView()
        }
    }

    private func accessStyle(_ mark: PermissionRow.Mark) -> AnyShapeStyle {
        switch mark {
        case .granted: AnyShapeStyle(Palette.greenText)
        case .missing, .earlierBuild: AnyShapeStyle(Palette.orangeText)
        case .checking, .notNeeded: AnyShapeStyle(.secondary)
        }
    }

    // MARK: Запомненные мониторы

    /// Набор мониторов: понятное имя («TriFold-L, TriFold-M, TriFold-R и экран ноутбука»), отличие и подключены ли сейчас, сколько профилей.
    /// «Забыть» — только у неподключённых: вопрос встаёт вместо строки подробностей, «Отмена» — на место «Забыть», «Забыть» вопроса —
    /// левее (узкая панель: кнопки — своей строкой под текстом, рядом с ним их сжимало бы; двойной щелчок по «Забыть» набор не сотрёт).
    private func rememberedRow(_ row: RememberedMonitorsRow) -> some View {
        let asking = model.pendingDeletion == row.id
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(Typo.row)
                    .fixedSize(horizontal: false, vertical: true)
                DetailsOrQuestion(
                    asking: asking,
                    question: Text("\(Text("Забыть эти мониторы?").fontWeight(.semibold)) Их профили тоже сотрутся"),
                    frameID: "monitors.forget.question"
                ) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if row.isConnected {
                            Image(systemName: "circle.fill")
                                .font(.system(size: 6))
                                .foregroundStyle(Palette.green)
                                .accessibilityHidden(true)
                        }
                        Text(row.detail)
                            .font(Typo.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if row.canForget {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    if asking {
                        Button("Забыть", role: .destructive) { model.confirmDeletionTapped() }
                            .buttonStyle(.borderedProminent)
                            .tint(Color.red)
                            .fixedSize()
                            .disabled(!model.canConfirmDeletion)
                            .registerFrame("monitors.forget.confirm")
                        Button { model.cancelDeletion() } label: {
                            Text("Отмена").frame(minWidth: QuestionButtons.cancelLabelMinWidth)
                        }
                        .buttonStyle(.bordered)
                        .fixedSize()
                        .keyboardShortcut(.cancelAction)  // Esc снимает вопрос, а не закрывает панель
                        .registerFrame("monitors.forget.cancel")
                    } else {
                        Button { model.requestDeletion(of: row.id) } label: {
                            Text("Забыть…").frame(minWidth: QuestionButtons.cancelLabelMinWidth)
                        }
                        .buttonStyle(.bordered)
                        .fixedSize()
                        .disabled(model.activity != nil || !model.availability.deleteProfile)
                        .help("Забыть эти мониторы и их профили")
                        .registerFrame("monitors.forget.\(row.id)")
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .accessibilityElement(children: .contain)
        .registerFrame("monitors.row.\(row.id)")
    }

    /// То, что нужно редко: раскрывается по «Дополнительно».
    @ViewBuilder
    private var advancedBlock: some View {
        section("Отдельные шаги") {
            RowGroup {
                ForEach(Array(Self.steps.enumerated()), id: \.element.title) { index, step in
                    if index > 0 { GroupDivider(inset: 14) }
                    stepRow(step)
                }
            }
            HintLine(text: "«Запомнить» и «Вернуть» делают оба шага сразу. Здесь — по одному.")
        }
        section("Проверка мониторов") {
            RowGroup {
                ForEach(Array(WriteCheck.allCases.enumerated()), id: \.element) { index, check in
                    if index > 0 { GroupDivider(inset: 14) }
                    writeCheckRow(check)
                }
            }
            if model.activity == .checkingWrite {
                HintLine(text: "Идёт проверка — около 25 секунд. Мониторы сами встанут на места, ничего не нажимайте.", symbol: "hourglass", tone: Palette.blue)
            } else if let last = model.lastWriteCheck {
                writeCheckResult(last)
            }
            if let hint = ActionHints.writeCheck(
                availability: model.availability, context: model.actionContext, isChecking: model.activity == .checkingWrite
            ) {
                HintLine(text: hint)
            }
            HintLine(text: "Если после «Вернуть» мониторы встают не туда. Они на 20 секунд сдвинутся и вернутся сами, картинка может моргнуть.")
        }
        section("Паузы ожидания") {
            RowGroup {
                ForEach(Array(RestoreTuning.Field.allCases.enumerated()), id: \.element) { index, field in
                    if index > 0 { GroupDivider(inset: 14) }
                    tuningRow(field)
                }
            }
            HStack(alignment: .center, spacing: 12) {
                HintLine(text: "Действует со следующего раза.")
                Spacer(minLength: 8)
                Button("Сбросить") { model.resetTuning() }
                    .buttonStyle(.bordered)
                    .disabled(model.settings.tuning == .standard)
                    .registerFrame("settings.resetTuning")
            }
        }
    }

    // MARK: Отдельные шаги

    /// Строка отдельного шага: что (мониторы или окна) и две кнопки — запомнить только это или вернуть только это.
    private struct Step {
        let title: String
        /// Значок — ЧТО (мониторы или окна), глагол на кнопке — что сделать с ним.
        let symbol: String
        let save: (command: AppCommand, activity: Activity)
        let restore: (command: AppCommand, activity: Activity)
    }

    private static let steps: [Step] = [
        Step(title: "Только мониторы", symbol: PanoIcon.externalDisplay,
             save: (.saveLayout, .savingLayout), restore: (.applyLayout, .applyingLayout)),
        Step(title: "Только окна", symbol: PanoIcon.window,
             save: (.saveWindows, .savingWindows), restore: (.applyWindows, .applyingWindows)),
    ]

    private func stepRow(_ step: Step) -> some View {
        HStack(spacing: 12) {
            Image(systemName: step.symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(step.title)
                .font(Typo.row)
                .lineLimit(1)
            Spacer(minLength: 8)
            stepButton("Запомнить", step.save, help: "\(step.title): запомнить, как стоят сейчас")
            stepButton("Вернуть", step.restore, help: "\(step.title): вернуть, как запомнено")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .accessibilityElement(children: .contain)
    }

    private func stepButton(_ verb: String, _ step: (command: AppCommand, activity: Activity), help: String) -> some View {
        let busy = model.activity == step.activity
        let enabled = model.availability.isEnabled(step.command) && (model.activity == nil || busy)
        return Button(busy ? step.activity.title : verb) { model.perform(step.command) }
            .buttonStyle(.bordered)
            .fixedSize()
            .disabled(!enabled)
            .help(help)
            .registerFrame("settings.advanced.\(step.command.testName)")
    }

    // MARK: Части

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(Typo.title)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    /// «Стекло окна»: насколько окно прозрачное (как ползунок в DeskOS). Окно меняется сразу, файл пишется, когда ползунок отпустили.
    private var glassRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Что левее и что правее — сказано подписями у самого ползунка: пояснение строкой было бы лишним текстом.
            Text("Стекло окна")
                .font(Typo.row)
            HStack(spacing: 10) {
                Text("плотнее")
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
                PanoSlider(
                    value: Binding(get: { model.settings.windowGlass }, set: { model.setWindowGlass($0, persist: false) }),
                    in: 0...1,
                    step: WindowGlassDefaults.step,
                    accessibilityLabel: "Стекло окна",
                    valueText: { "\(Int(($0 * 100).rounded())) процентов прозрачности" },
                    onEditingChanged: { editing in
                        if !editing { model.persistWindowGlass() }
                    }
                )
                .registerFrame("settings.windowGlass")
                Text("прозрачнее")
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>, testID: String, enabled: Bool = true) -> some View {
        Toggle(isOn: isOn) {
            // Подпись — на всю ширину строки, переключатель — у правого края: строки группы выровнены по одному краю, как в
            // «Системных настройках» (раньше короткая подпись вставала посередине и строка казалась вложенной).
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typo.row)
                Text(subtitle)
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(PanoSwitchStyle())
        .disabled(!enabled)
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .registerFrame(testID)
    }

    private func writeCheckRow(_ check: WriteCheck) -> some View {
        // Ящик узкий: описание — на всю ширину сверху, кнопки — отдельной строкой снизу у правого края. Рядом с текстом две кнопки вопроса
        // сузили бы его, строка выросла бы, и «Отмена» уехала бы с места «Проверить…».
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(check.title)
                    .font(Typo.row)
                Text(check.hint)
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if model.pendingWriteCheck == check {
                    // «Отмена» стоит на правом краю — ровно там, где была «Проверить…» (и не уже её): быстрый двойной щелчок по прежней
                    // кнопке попадает в безопасную, а «Начать» левее. К тому же модель молча игнорирует «Начать» первые 0,7 с после вопроса.
                    // Кнопки не сжимаются (иначе «Отмена» стала бы уже «Проверить…»): тесниться — тексту вопроса.
                    Text("Мониторы сдвинутся. Начать?")
                        .font(Typo.caption.weight(.semibold))
                        .foregroundStyle(Palette.orangeText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 8)
                    Button("Начать") { model.confirmWriteCheckTapped() }
                        .buttonStyle(.borderedProminent)
                        .fixedSize()
                        .disabled(!model.canConfirmWriteCheck)
                        .registerFrame("settings.writeCheck.start")
                    Button { model.cancelWriteCheck() } label: {
                        Text("Отмена").frame(minWidth: QuestionButtons.cancelLabelMinWidth)
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .registerFrame("settings.writeCheck.cancel")
                } else {
                    Spacer(minLength: 0)
                    Button { model.requestWriteCheck(check) } label: {
                        Text("Проверить…").frame(minWidth: QuestionButtons.cancelLabelMinWidth)
                    }
                        .buttonStyle(.bordered)
                        .fixedSize()
                        .disabled(!model.availability.writeCheck || model.activity != nil || model.pendingWriteCheck != nil)
                        .registerFrame("settings.writeCheck.\(check.rawValue)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
    }

    private func writeCheckResult(_ record: WriteCheckRecord) -> some View {
        let ok = record.result.kind == .done
        let when = RussianText.when(record.at, now: model.now, timeZone: timeZone)
        let message = ActionMessages.writeCheckDetail(record.result)
        return HintLine(
            text: "Последняя проверка (\(when)): \(message)",
            symbol: ok ? "checkmark.circle.fill" : "xmark.octagon.fill",
            tone: ok ? Palette.green : Palette.red)
    }

    // MARK: Паузы ожидания

    /// Пауза — системным списком готовых значений (как в «Системных настройках»), а не самодельным «− 3 с +».
    private func tuningRow(_ field: RestoreTuning.Field) -> some View {
        let value = model.settings.tuning.value(field)
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(field.title)
                    .font(Typo.row)
                Text(field.hint)
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            PanoPopUp(
                items: Self.tuningChoices(field, current: value).map { .init(id: $0, title: RussianText.elapsed($0)) },
                selection: value,
                accessibilityLabel: field.title,
                onSelect: { seconds in model.setTuning(field, to: seconds) }
            )
            .registerFrame("settings.tuning.\(field)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
    }

    /// Готовые значения пауз, секунды.
    static let tuningPresets = [1, 2, 3, 5, 6, 8, 10, 15, 20, 30, 45, 60, 90, 120, 180, 300]

    /// Что предложить в списке паузы: готовые значения в пределах поля (и кратные его шагу), значение по умолчанию и нынешнее —
    /// даже если его нет среди готовых (его могли поставить раньше или вписать в файл настроек).
    static func tuningChoices(_ field: RestoreTuning.Field, current: Int) -> [Int] {
        var values = Set(tuningPresets.filter { field.range.contains($0) && $0 % field.step == 0 })
        values.insert(RestoreTuning.standard.value(field))
        values.insert(current)
        return values.sorted()
    }
}

/// Подробности строки и вопрос — на одном месте: вопрос встаёт вместо подробностей, а высота места заранее взята по большему из двух.
/// Поэтому кнопки под ним (и «Отмена» на месте «Забыть») с появлением вопроса не сдвигаются ни на точку, и шрифт вопроса не приходится
/// сжимать.
private struct DetailsOrQuestion<Details: View>: View {
    let asking: Bool
    let question: Text
    let frameID: String
    @ViewBuilder let details: Details

    var body: some View {
        ZStack(alignment: .topLeading) {
            details
                .opacity(asking ? 0 : 1)
                .accessibilityHidden(asking)
            question
                .font(Typo.row)
                .foregroundStyle(Palette.redText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(asking ? 1 : 0)
                .accessibilityHidden(!asking)
                .modifier(RegisterWhen(active: asking, id: frameID))
        }
    }
}
