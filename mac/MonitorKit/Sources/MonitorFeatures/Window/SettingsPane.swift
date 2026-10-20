import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Панель «Настройки» — открывается справа (сцены `Settings` нет). Сверху два переключателя, которые нужны всем: запуск при входе и
// «Возвращать само». Всё остальное (отдельные действия, проверка записи, паузы ожидания) спрятано под «Для тонкой настройки»: открывать
// это нужно редко. Переключатель и шаговик — свои (`GlassSwitchStyle`, `ValueStepper`): системные стоят на AppKit.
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
                    .buttonStyle(GlassButtonStyle(.regular))
                    .disabled(model.settings.tuning == .standard)
                    .registerFrame("settings.resetTuning")
            }
        }
    }

    // MARK: Отдельные действия

    private struct Advanced {
        let command: AppCommand
        let title: String
        let symbol: String
        let activity: Activity
    }

    private static let advanced: [Advanced] = [
        Advanced(command: .saveLayout, title: SaveButtonTitles.layout, symbol: "square.and.arrow.down", activity: .savingLayout),
        Advanced(command: .saveWindows, title: SaveButtonTitles.windows, symbol: "macwindow.badge.plus", activity: .savingWindows),
        Advanced(command: .applyLayout, title: "Применить раскладку экранов", symbol: "checkmark.circle", activity: .applyingLayout),
        Advanced(command: .applyWindows, title: "Применить окна", symbol: "macwindow", activity: .applyingWindows),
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
            Button("Выполнить") { model.perform(item.command) }
                .buttonStyle(GlassButtonStyle(.regular))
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

    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>, testID: String, enabled: Bool = true) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typo.row)
                Text(subtitle)
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(GlassSwitchStyle())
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
                    Text("Экраны сдвинутся. Начать?")
                        .font(Typo.caption.weight(.semibold))
                        .foregroundStyle(Palette.orange)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Button("Начать") { model.confirmWriteCheckTapped() }
                        .buttonStyle(GlassButtonStyle(.prominent))
                        .disabled(!model.canConfirmWriteCheck)
                        .registerFrame("settings.writeCheck.start")
                    Button { model.cancelWriteCheck() } label: {
                        Text("Отмена").frame(minWidth: QuestionButtons.cancelLabelMinWidth)
                    }
                    .buttonStyle(GlassButtonStyle(.regular))
                    .registerFrame("settings.writeCheck.cancel")
                } else {
                    Spacer(minLength: 0)
                    Button("Проверить…") { model.requestWriteCheck(check) }
                        .buttonStyle(GlassButtonStyle(.regular))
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
