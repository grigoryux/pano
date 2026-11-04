import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// «Скорость курсора» в «Настройках»: переключатель, прибавка к максимуму macOS ползунком и одна строка о том, что со ступенью.
// Прибавка — на сколько процентов дальше проходит курсор при том же движении руки (+45 % — «полтора деления» сверх 9 из 9).
// Ползунок меняет скорость сразу, пока его тянут; файл настроек пишется, когда отпустили (как у «Стекла окна»).
// ═══════════════════════════════════════════════════════════════════════════════

struct PointerSpeedRow: View {
    let model: AppModel

    private var setting: PointerSpeedSetting { model.settings.pointerSpeed }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { setting.enabled }, set: { model.setPointerSpeedEnabled($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Скорость курсора")
                        .font(Typo.row)
                    Text("Быстрее, чем позволяет macOS.")
                        .font(Typo.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(PanoSwitchStyle())
            .registerFrame("settings.pointerSpeed.enabled")

            if setting.enabled {
                HStack(spacing: 10) {
                    PanoSlider(
                        value: Binding(get: { Double(setting.percent) }, set: { model.setPointerSpeedPercent($0, persist: false) }),
                        in: Double(PointerSpeedSetting.range.lowerBound)...Double(PointerSpeedSetting.range.upperBound),
                        step: Double(PointerSpeedSetting.step),
                        accessibilityLabel: "Прибавка к скорости курсора",
                        valueText: { "на \(Int($0)) процентов быстрее максимума" },
                        onEditingChanged: { editing in
                            if !editing { model.persistPointerSpeed() }
                        }
                    )
                    .registerFrame("settings.pointerSpeed.percent")
                    Text("+\(setting.percent) %")
                        .font(Typo.number(13, weight: .medium))
                        .monospacedDigit()
                        .frame(width: 58, alignment: .trailing)
                }
            }
            note
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    /// Одна строка о ступени. Показывается только то, что подходит выбору: пока слой не ответил на только что нажатый переключатель,
    /// прежний итог («выключено», «прежняя программа») под включённым переключателем не мелькает.
    @ViewBuilder
    private var note: some View {
        switch model.pointerSpeedState {
        case .failed(let message):
            HintLine(text: message, symbol: "exclamationmark.triangle.fill", tone: Palette.orange)
            Button("Повторить") { model.retryPointerSpeed() }
                .buttonStyle(.bordered)
                .registerFrame("settings.pointerSpeed.retry")
        case .needsMaximum where setting.enabled:
            HintLine(text: "Прибавка не действует: поставьте скорость в «Системных настройках» на максимум.", symbol: "info.circle", tone: Palette.orange)
        case .active where setting.enabled:
            HintLine(text: "Работает, пока PANO запущена.", symbol: "checkmark.circle.fill", tone: Palette.green)
            // Без запуска при входе после перезагрузки курсор будет обычным, пока PANO не откроют: это не «успех», а дело владельца.
            if !model.login.enabled {
                HintLine(text: "Чтобы работало после перезагрузки, включите «Запускать при входе в Mac».", symbol: "info.circle", tone: Palette.orange)
            }
        case .legacyHelperRunning where !setting.enabled:
            HintLine(text: "Сейчас скорость даёт отдельная фоновая программа. Включите — PANO заменит её.")
        default:
            EmptyView()
        }
    }
}
