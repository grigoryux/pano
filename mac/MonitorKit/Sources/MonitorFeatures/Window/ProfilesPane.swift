import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Панель «Расстановки»: сверху — расстановки окон подключённого набора мониторов (выбранная — «Выбрана»; «Включить», «Переименовать»,
// «Удалить», «Запомнить как новую»); у новых мониторов своих нет, а у прежних есть — «С прежних мониторов» с их именами и «Перенести».
// Ниже — наборы мониторов (положение мониторов и окна каждого набора, удаление набора). Удаление
// просит подтверждения прямо в строке: вопрос обычного размера встаёт вместо строки подробностей, а под ним «Удалить · Отмена».
// Системный лист к окну, стоящему за экраном, прикрепляться не должен. «Отмена» встаёт на место кнопки, вызвавшей вопрос, и строка
// при этом не меняет высоту: двойной щелчок не удаляет.
// ═══════════════════════════════════════════════════════════════════════════════

struct ProfilesPane: View {
    let model: AppModel

    var body: some View {
        PaneContainer(
            title: "Расстановки",
            subtitle: "Разные расстановки окон для одних мониторов. После сна вернётся выбранная."
        ) {
            let carryOver = model.carryOverSource
            if model.hasCurrentSet || carryOver != nil {
                sectionTitle("Для этих мониторов")
                if let carryOver {
                    CarryOverBlock(model: model, source: carryOver)
                } else if model.arrangements.isEmpty {
                    HintLine(text: "Пока пусто. Расставьте окна и нажмите «Запомнить».")
                } else {
                    RowGroup {
                        ForEach(Array(model.arrangements.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { GroupDivider(inset: 14) }
                            ArrangementRowView(item: item, model: model)
                        }
                    }
                }
                // Пока предлагается перенос, новой расстановки нет (как и «+» в шапке): своя расстановка у этих мониторов закрыла бы
                // перенос прежних — «Запомнить» в этом случае переносит их и добавляет окна сейчас третьей.
                if carryOver == nil {
                    Button {
                        model.perform(.saveNewArrangement)
                    } label: {
                        Label(model.activity == .savingArrangement ? Activity.savingArrangement.title : "Новая расстановка",
                              systemImage: model.activity == .savingArrangement ? PanoIcon.busy : "plus")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.activity != nil || !model.canSaveNewArrangement)
                    .help("Запомнить, как всё стоит сейчас, новой расстановкой")
                    .registerFrame("arrangements.new")
                }
            }
            if model.profiles.isEmpty {
                emptyState
            } else {
                sectionTitle("Наборы мониторов")
                RowGroup {
                    ForEach(Array(model.profiles.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { GroupDivider(inset: 58) }
                        ProfileRowView(row: row, model: model)
                    }
                }
                HintLine(text: "Другие мониторы — другой набор: он запомнится отдельно.")
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private var emptyState: some View {
        Card {
            VStack(spacing: 10) {
                Image(systemName: PanoIcon.profiles)
                    .font(.system(size: 26, weight: .regular))
                    .foregroundStyle(Palette.neutral)
                Text("Расстановок пока нет")
                    .font(Typo.title)
                Text("Расставьте окна и нажмите «Запомнить».")
                    .font(Typo.row.weight(.regular))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Запомнить сейчас") { model.perform(.remember) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.availability.isEnabled(.remember))
                    .registerFrame("profiles.rememberNow")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        }
    }

    /// Мониторы набора слева направо, ноутбук последним — как карточки экранов на странице. Где стоит каждый, видно по холсту, если
    /// все мониторы набора на нём есть (подключены или ждут пунктиром); иначе — по месту из имени: левая, средняя, правая, …, ноутбук.
    static func ordered(_ screens: [DisplayProfileSummary.Screen], on canvas: [CanvasMonitor]) -> [DisplayProfileSummary.Screen] {
        let bySlot = Dictionary(canvas.map { ($0.slot, $0) }, uniquingKeysWith: { first, _ in first })
        if !screens.isEmpty, screens.allSatisfy({ bySlot[$0.slot] != nil }) {
            return ScreenCards.ordered(screens.compactMap { bySlot[$0.slot] }).compactMap { monitor in
                screens.first { $0.slot == monitor.slot }
            }
        }
        func rank(_ slot: SlotID) -> Int {
            let base = slot.rawValue.split(separator: " ").first.map(String.init) ?? slot.rawValue
            return switch base {
            case "левая": 0
            case "средняя": 1
            case "правая": 2
            case "ноутбук": 4
            default: 3
            }
        }
        return screens.enumerated()
            .sorted { (rank($0.element.slot), $0.offset) < (rank($1.element.slot), $1.offset) }
            .map(\.element)
    }
}

/// Расстановки прежних мониторов, которые можно перенести на эти: их имена капсулами и «Перенести» отдельной строкой у правого края
/// (панель узкая — рядом с текстом кнопку сжимало бы). Окна при переносе не двигаются: встанут по нажатию на капсулу или «Вернуть».
private struct CarryOverBlock: View {
    let model: AppModel
    let source: CarryOverSource

    var body: some View {
        let busy = model.activity == .carryingOver
        RowGroup {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("С прежних мониторов")
                        .font(Typo.row)
                    FlowLayout(spacing: 6, lineSpacing: 4) {
                        ForEach(source.arrangements) { item in
                            // Имя не переносится внутри капсулы: целиком уходит на следующую строку.
                            Text(item.name)
                                .font(Typo.caption.weight(.medium))
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Palette.chip))
                        }
                    }
                }
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Button(busy ? Activity.carryingOver.title : "Перенести") {
                        model.perform(.carryOverArrangements(from: source.setID, apply: nil))
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .disabled(model.activity != nil || !model.canCarryOver)
                    .help(model.carryOverHint ?? "Расстановки встанут на эти мониторы — окна не сдвинутся")
                    .registerFrame("arrangements.carryOver")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .accessibilityElement(children: .contain)
    }
}

/// Подробности строки и вопрос удаления — на одном месте: вопрос встаёт вместо подробностей, а высота места заранее взята по большему
/// из двух. Поэтому кнопки под ним (и «Отмена» на месте корзины) с появлением вопроса не сдвигаются ни на точку, и шрифт вопроса не
/// приходится сжимать, как когда он теснился в строке кнопок.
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

/// Рамка для тестов — только пока вид на самом деле показан.
private struct RegisterWhen: ViewModifier {
    let active: Bool
    let id: String

    func body(content: Content) -> some View {
        if active {
            content.registerFrame(id)
        } else {
            content
        }
    }
}

/// Строка расстановки: имя (или поле имени), сколько окон на скольких столах и когда запомнена (или вопрос удаления); справа —
/// «Выбрана» или «Включить»; ниже — «Переименовать» и «Удалить» (или «Удалить · Отмена» вопроса / кнопки имени).
private struct ArrangementRowView: View {
    let item: ArrangementInfo
    let model: AppModel
    @Environment(\.timeZone) private var timeZone

    private var renaming: Bool { model.renamingArrangement == item.id }
    private var asking: Bool { model.pendingArrangementDeletion == item.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                if renaming {
                    PanoTextField(
                        text: Binding(get: { model.arrangementDraft }, set: { model.arrangementDraft = $0 }),
                        prompt: "Имя расстановки", autoFocus: true, onSubmit: { model.commitRename() })
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(Typo.row)
                            .lineLimit(1)
                        DetailsOrQuestion(
                            asking: asking, question: Text("Удалить расстановку «\(item.name)»?"), frameID: "arrangement.question"
                        ) {
                            Text(details)
                                .font(Typo.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    if item.isActive {
                        StatusPill("Выбрана", tone: Palette.accent, symbol: "checkmark")
                    } else {
                        let busy = model.activity == .applyingArrangement && model.applyingArrangement?.id == item.id
                        Button(busy ? Activity.applyingArrangement.title : "Включить") { model.perform(.applyArrangement(item.id)) }
                            .buttonStyle(.bordered)
                            .fixedSize()
                            .disabled(model.activity != nil || !model.canApplyArrangement)
                            .help(model.applyArrangementHint ?? "Всё встанет, как в ней")
                            .registerFrame("arrangement.switch.\(item.id)")
                    }
                }
            }
            controls
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .accessibilityElement(children: .contain)
        .registerFrame("arrangement.row.\(item.id)")
    }

    /// «9 окон на 4 столах · сегодня в 15:30».
    private var details: String {
        var text = item.summary
        if let savedAt = item.savedAt { text += " · " + RussianText.dayAndClock(savedAt, now: model.now, timeZone: timeZone) }
        return text
    }

    @ViewBuilder
    private var controls: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            if asking {
                // Вопрос — выше, на месте подробностей. «Отмена» — на правом краю, где была корзина (двойной щелчок по корзине не удалит).
                Button("Удалить", role: .destructive) { model.confirmArrangementDeletionTapped() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.red)
                    .fixedSize()
                    .disabled(!model.canConfirmArrangementDeletion)
                    .registerFrame("arrangement.confirmDelete")
                Button { model.cancelArrangementDeletion() } label: {
                    Text("Отмена").frame(minWidth: QuestionButtons.cancelLabelMinWidth)
                }
                .buttonStyle(.bordered)
                .fixedSize()
                .keyboardShortcut(.cancelAction)  // Esc снимает вопрос, а не закрывает панель
                .registerFrame("arrangement.cancelDelete")
            } else if renaming {
                Button("Сохранить") { model.commitRenameTapped() }
                    .buttonStyle(.borderedProminent)
                    .fixedSize()
                    .registerFrame("arrangement.saveName")
                Button { model.cancelRename() } label: {
                    Text("Отмена").frame(minWidth: QuestionButtons.cancelLabelMinWidth)
                }
                .buttonStyle(.bordered)
                .fixedSize()
                .keyboardShortcut(.cancelAction)  // Esc в поле отменяет имя, а не закрывает панель
                .registerFrame("arrangement.cancelName")
            } else {
                Button("Переименовать") { model.beginRename(item.id) }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .disabled(model.activity != nil)
                    .registerFrame("arrangement.rename.\(item.id)")
                Button {
                    model.requestArrangementDeletion(item.id)
                } label: {
                    Label("Удалить", systemImage: "trash")
                        .labelStyle(.titleAndIcon)
                        .frame(minWidth: QuestionButtons.cancelLabelMinWidth)
                }
                .buttonStyle(.bordered)
                .fixedSize()
                .disabled(model.activity != nil)
                .registerFrame("arrangement.delete.\(item.id)")
            }
        }
    }
}

private struct ProfileRowView: View {
    let row: ProfileRow
    let model: AppModel
    @Environment(\.timeZone) private var timeZone

    private var asking: Bool { model.pendingDeletion == row.id }

    var body: some View {
        // Боковая панель узкая (430 pt): сведения о наборе — сверху на всю ширину, кнопки удаления — отдельной строкой снизу у правого края. Рядом они
        // сжимали бы друг друга: «Удалить» превращалась в столбик букв, а «Отмена» уезжала с места корзины.
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                // Два монитора: набор мониторов (знак расстановок окон — у самих расстановок).
                Image(systemName: PanoIcon.monitorSet)
                    .font(.system(size: 18, weight: .regular))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(row.isCurrent ? AnyShapeStyle(Palette.green) : AnyShapeStyle(.secondary))
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(row.title)
                            .font(Typo.row)
                        if row.isCurrent {
                            StatusPill("Подключён сейчас", tone: Palette.green, symbol: "checkmark")
                        }
                    }
                    FlowLayout(spacing: 6, lineSpacing: 4) {
                        ForEach(ProfilesPane.ordered(row.screens, on: model.canvas.monitors), id: \.slot) { screen in
                            // Имя не переносится внутри капсулы: целиком уходит на следующую строку.
                            Text(screen.name)
                                .font(Typo.caption.weight(.medium))
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Palette.chip))
                        }
                    }
                    DetailsOrQuestion(
                        asking: asking,
                        question: Text("\(Text("Удалить набор?").fontWeight(.semibold)) Сотрутся и все его расстановки"),
                        frameID: "profile.question"
                    ) {
                        Text(row.summaryLine(now: model.now, timeZone: timeZone))
                            .font(Typo.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            deleteControls
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var deleteControls: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            if asking {
                // Вопрос — выше, на месте подробностей. «Отмена» — на правом краю, ровно где была корзина (и не уже её): двойной щелчок
                // по корзине не удалит набор, а «Удалить» левее (модель ещё и молча игнорирует его первые 0,7 с после вопроса).
                Button("Удалить", role: .destructive) { model.confirmDeletionTapped() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.red)
                    .fixedSize()
                    .disabled(!model.canConfirmDeletion)
                    .registerFrame("profile.confirm")
                Button { model.cancelDeletion() } label: {
                    Text("Отмена").frame(minWidth: QuestionButtons.cancelLabelMinWidth)
                }
                .buttonStyle(.bordered)
                .fixedSize()
                .keyboardShortcut(.cancelAction)  // Esc снимает вопрос, а не закрывает панель
                .registerFrame("profile.cancel")
            } else {
                Button {
                    model.requestDeletion(of: row.id)
                } label: {
                    Label("Удалить", systemImage: "trash")
                        .labelStyle(.titleAndIcon)
                        .frame(minWidth: QuestionButtons.cancelLabelMinWidth)
                }
                .buttonStyle(.bordered)
                .fixedSize()
                .disabled(model.activity != nil || !model.availability.deleteProfile)
                .help("Удалить набор и все его расстановки")
                .registerFrame("profile.delete.\(row.id)")
            }
        }
    }
}
