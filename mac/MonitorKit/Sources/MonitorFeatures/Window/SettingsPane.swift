import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Панель «Настройки» — одна из панелей окна (сцены `Settings` нет): вход при загрузке, автовосстановление, паузы
// ожидания. Переключатель и шаговик — свои (`GlassSwitchStyle`, `ValueStepper`): системные стоят на AppKit.
// ═══════════════════════════════════════════════════════════════════════════════

struct SettingsPane: View {
    let model: AppModel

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
