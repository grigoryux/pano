import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Панель «Настройки» — одна из панелей окна (сцены `Settings` нет): вход при загрузке, автовосстановление, паузы
// ожидания. Переключатель и шаговик — свои (`GlassSwitchStyle`, `ValueStepper`): системные стоят на AppKit.
// ═══════════════════════════════════════════════════════════════════════════════

struct SettingsPane: View {
    let model: AppModel
    @Environment(\.timeZone) private var timeZone

    var body: some View {
        PaneContainer(title: "Настройки") {
            section("Запуск") {
                RowGroup {
                    toggleRow(
                        title: "Открывать при входе в Mac",
                        subtitle: "Значок появится в строке меню сам, окно при этом не открывается.",
                        isOn: Binding(get: { model.login.enabled }, set: { model.setLoginItem($0) }),
                        testID: "settings.loginItem"
                    )
                }
                if let problem = model.login.problem {
                    HintLine(text: problem, symbol: "exclamationmark.triangle.fill", tone: Palette.orange)
                }
            }
            section("Автовосстановление") {
                RowGroup {
                    toggleRow(
                        title: "Возвращать раскладку и окна само",
                        subtitle: "Когда выключено, программа только записывает в журнал, что сделала бы, — так удобно проверить её в первые дни.",
                        isOn: Binding(get: { model.settings.autoRestore }, set: { model.perform(.setAutoRestore($0)) }),
                        testID: "settings.autoRestore",
                        enabled: model.availability.autoRestore
                    )
                }
                if !model.availability.autoRestore {
                    HintLine(text: "Сейчас переключить нельзя: слой экранов не работает или файл раскладок повреждён.", symbol: "info.circle")
                }
            }
            section("Затемнение экранов") {
                let screens = model.canvas.monitors.filter { $0.presence == .active }
                if screens.isEmpty {
                    HintLine(text: "Экраны ещё не прочитаны.")
                } else {
                    RowGroup {
                        ForEach(Array(screens.enumerated()), id: \.element.id) { index, monitor in
                            if index > 0 { GroupDivider(inset: 14) }
                            dimmingRow(monitor)
                        }
                    }
                }
                HStack(alignment: .center, spacing: 12) {
                    HintLine(text: "Яркость этих панелей с Mac не управляется, поэтому программа накладывает на экран тёмный прозрачный слой: картинка тускнеет, а сама подсветка остаётся прежней. Слой не мешает мыши и окнам; темнее 70 % не делается.")
                    Spacer(minLength: 8)
                    Button("Убрать затемнение") { model.resetDimming() }
                        .buttonStyle(GlassButtonStyle(.regular))
                        .disabled(!model.isDimmed)
                        .registerFrame("settings.resetDimming")
                }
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
                if let hint = writeCheckHint {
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
            if let version = model.versionText {
                section("О программе") {
                    RowGroup {
                        HStack {
                            Text("Версия")
                                .font(Typo.row)
                            Spacer()
                            Text(version)
                                .font(Typo.number(12, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                    }
                }
            }
        }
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

    private func dimmingRow(_ monitor: CanvasMonitor) -> some View {
        let percent = model.dimmingPercent(for: monitor.slot)
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(monitor.name)
                    .font(Typo.row)
                Text(percent == 0 ? "не затемнён" : "затемнён на \(percent) %")
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            ValueStepper(
                "\(percent) %",
                canDecrease: percent > 0,
                canIncrease: percent < DimmingRules.maximum,
                decrease: { model.adjustDimming(monitor.slot, by: -1) },
                increase: { model.adjustDimming(monitor.slot, by: 1) }
            )
            .registerFrame("settings.dimming.\(monitor.slot.rawValue)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
    }

    private func writeCheckRow(_ check: WriteCheck) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(check.title)
                    .font(Typo.row)
                Text(check.hint)
                    .font(Typo.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if model.pendingWriteCheck == check {
                VStack(alignment: .trailing, spacing: 6) {
                    Text("Экраны сдвинутся. Начать?")
                        .font(Typo.caption.weight(.semibold))
                        .foregroundStyle(Palette.orange)
                    HStack(spacing: 6) {
                        Button("Отмена") { model.cancelWriteCheck() }
                            .buttonStyle(GlassButtonStyle(.regular))
                            .registerFrame("settings.writeCheck.cancel")
                        Button("Начать") { model.confirmWriteCheckTapped() }
                            .buttonStyle(GlassButtonStyle(.prominent))
                            .registerFrame("settings.writeCheck.start")
                    }
                }
            } else {
                Button("Проверить…") { model.requestWriteCheck(check) }
                    .buttonStyle(GlassButtonStyle(.regular))
                    .disabled(!model.availability.writeCheck || model.activity != nil || model.pendingWriteCheck != nil)
                    .registerFrame("settings.writeCheck.\(check.rawValue)")
            }
        }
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

    /// Почему проверку сейчас не начать (нет — можно).
    private var writeCheckHint: String? {
        guard !model.availability.writeCheck, model.activity != .checkingWrite else { return nil }
        if model.actionContext.displayBusy { return "Подождите: экраны ещё меняются." }
        if !model.actionContext.hasLayoutProfile { return "Сначала сохраните раскладку на панели «Сейчас»: из неё берутся места экранов." }
        if !model.actionContext.setIsComplete { return "Набор неполный — подождите, пока подключатся все экраны." }
        return "Сейчас проверку не начать: слой экранов не работает."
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
