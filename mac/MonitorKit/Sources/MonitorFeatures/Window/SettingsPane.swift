import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Панель «Настройки» — открывается справа (сцены `Settings` нет). Сверху два переключателя, которые нужны всем: запуск при входе и
// «Возвращать само», затем «Стекло окна». Всё остальное (отдельные действия, проверка записи, паузы ожидания) спрятано под «Для тонкой
// настройки»: открывать это нужно редко. Переключатель и ползунок — системные (`PanoSwitchStyle`, `PanoSlider`), кнопки — системные;
// шаговик — свой (`ValueStepper`): системный стоит на AppKit и не рисуется на листе.
// ═══════════════════════════════════════════════════════════════════════════════

struct SettingsPane: View {
    let model: AppModel
    @Environment(\.timeZone) private var timeZone

    var body: some View {
        PaneContainer(title: "Настройки") {
            RowGroup {
                toggleRow(
                    title: "Возвращать само",
                    subtitle: "После сна и переподключения. Когда выключено, программа только записывает в журнал, что сделала бы, — так удобно проверить её в первые дни.",
                    isOn: Binding(get: { model.settings.autoRestore }, set: { model.perform(.setAutoRestore($0)) }),
                    testID: "settings.autoRestore",
                    enabled: model.availability.autoRestore
                )
                GroupDivider(inset: 14)
                toggleRow(
                    title: "Открывать при входе в Mac",
                    subtitle: "Значок появится в строке меню сам, окно при этом не открывается.",
                    isOn: Binding(get: { model.login.enabled }, set: { model.setLoginItem($0) }),
                    testID: "settings.loginItem"
                )
            }
            if !model.availability.autoRestore {
                HintLine(text: ActionHints.autoRestoreUnavailable, symbol: "info.circle")
            }
            if let problem = model.login.problem {
                HintLine(text: problem, symbol: "exclamationmark.triangle.fill", tone: Palette.orange)
            }

            RowGroup {
                glassRow
            }

            RowGroup {
                FoldRow(
                    title: "Для тонкой настройки",
                    subtitle: "Отдельные действия, проверка записи, паузы ожидания",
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

    /// То, что нужно редко: раскрывается по «Для тонкой настройки».
    @ViewBuilder
    private var advancedBlock: some View {
        section("Отдельные действия") {
            RowGroup {
                ForEach(Array(Self.advanced.enumerated()), id: \.element.command) { index, item in
                    if index > 0 { GroupDivider(inset: 14) }
                    advancedRow(item)
                }
            }
            HintLine(text: "«Запомнить» и «Вернуть» на главной странице делают оба шага сразу. Здесь — по одному, если нужно только одно.")
        }
        section("Проверка записи раскладки") {
            RowGroup {
                ForEach(Array(WriteCheck.allCases.enumerated()), id: \.element) { index, check in
                    if index > 0 { GroupDivider(inset: 14) }
                    writeCheckRow(check)
                }
            }
            if model.activity == .checkingWrite {
                HintLine(text: "Идёт проверка: экраны сдвинулись и сами встанут на место, около 25 секунд. Ничего не нажимайте.", symbol: "hourglass", tone: Palette.blue)
            } else if let last = model.lastWriteCheck {
                writeCheckResult(last)
            }
            if let hint = ActionHints.writeCheck(
                availability: model.availability, context: model.actionContext, isChecking: model.activity == .checkingWrite
            ) {
                HintLine(text: hint)
            }
            HintLine(text: "Экраны на несколько секунд сдвинутся и вернутся сами, картинка может моргнуть. Запись только на сеанс: постоянная раскладка macOS не меняется. Запускайте проверку, когда окна не нужны: пока она идёт, всё на экранах движется.")
        }
        section("Паузы ожидания") {
            RowGroup {
                ForEach(Array(RestoreTuning.Field.allCases.enumerated()), id: \.element) { index, field in
                    if index > 0 { GroupDivider(inset: 14) }
                    tuningRow(field)
                }
            }
            HStack(alignment: .center, spacing: 12) {
                HintLine(text: "Пороги уточняет журнал настоящих переподключений. Изменение действует со следующего ожидания.")
                Spacer(minLength: 8)
                Button("Сбросить") { model.resetTuning() }
                    .buttonStyle(.bordered)
                    .disabled(model.settings.tuning == .standard)
                    .registerFrame("settings.resetTuning")
            }
        }
    }

    // MARK: Отдельные действия

    private struct Advanced {
        let command: AppCommand
        let title: String
        /// Значок — ЧТО (экраны или окна), глагол на кнопке — что сделать с ним.
        let symbol: String
        let verb: String
        let activity: Activity
    }

    private static let advanced: [Advanced] = [
        Advanced(command: .saveLayout, title: SaveButtonTitles.layout, symbol: PanoIcon.externalDisplay, verb: "Запомнить", activity: .savingLayout),
        Advanced(command: .saveWindows, title: SaveButtonTitles.windows, symbol: PanoIcon.window, verb: "Запомнить", activity: .savingWindows),
        Advanced(command: .applyLayout, title: "Вернуть только экраны", symbol: PanoIcon.externalDisplay, verb: "Вернуть", activity: .applyingLayout),
        Advanced(command: .applyWindows, title: "Вернуть только окна", symbol: PanoIcon.window, verb: "Вернуть", activity: .applyingWindows),
    ]

    private func advancedRow(_ item: Advanced) -> some View {
        let busy = model.activity == item.activity
        let enabled = model.availability.isEnabled(item.command) && (model.activity == nil || busy)
        return HStack(spacing: 12) {
            Image(systemName: busy ? "ellipsis" : item.symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 20)
            Text(busy ? item.activity.title : item.title)
                .font(Typo.row)
            Spacer(minLength: 8)
            Button(item.verb) { model.perform(item.command) }
                .buttonStyle(.bordered)
                .disabled(!enabled)
                .registerFrame("settings.advanced.\(item.command.testName)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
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
            VStack(alignment: .leading, spacing: 2) {
                Text("Стекло окна")
                    .font(Typo.row)
                Text("Сквозь окно виден рабочий стол. Левее — плотнее и читаемее, правее — прозрачнее.")
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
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
                    Text("Экраны сдвинутся. Начать?")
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
            ValueStepper(
                RussianText.elapsed(value),
                canDecrease: value > field.range.lowerBound,
                canIncrease: value < field.range.upperBound,
                decrease: { model.adjustTuning(field, by: -1) },
                increase: { model.adjustTuning(field, by: 1) }
            )
            .registerFrame("settings.tuning.\(field)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
    }
}
