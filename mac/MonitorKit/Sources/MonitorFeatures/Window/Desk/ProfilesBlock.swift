import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Блок «Профили» — всё о профилях в одном месте наверху страницы (владелец 09.11.2026: «эта фича щас в трёх местах вместо одного
// нормально понятно реализованного блока»):
//   • заголовок «Профили» и строка выбранного профиля «Включён «Работа» · всё на месте» (точка — цветом по смыслу); справа — «Запомнить»
//     и «Вернуть» (только когда профиль выбран; «Вернуть» синяя, когда что-то не так). Пока мышь над «Вернуть», схема ниже показывает,
//     куда встанут окна (бывшее «Что изменится» — отдельной кнопки больше нет);
//   • разовое предложение взять профили прежних мониторов: «Взять» / «Не нужно»;
//   • карточки профилей с картинкой и «Новый профиль» — рядами с переносом;
//   • после «Вернуть» или нажатия на карточку, если вернулись не все окна, — список «Не вернула N окон»: значок и имя программы, причина
//     словами, «Отменить — поставить окна, как было до «Вернуть»» и «Скрыть»;
//   • внизу — «Возвращать после сна».
// Вопросы системы (доступ к окнам, ожидание мониторов, второй вход, сбои) — полосой над блоком (`SystemBannerView`), не здесь.
// ═══════════════════════════════════════════════════════════════════════════════

struct ProfilesBlock: View {
    let model: AppModel

    var body: some View {
        Card(padding: PageSection<EmptyView>.padding) {
            VStack(alignment: .leading, spacing: 14) {
                ProfilesHeader(model: model)
                if let prompt = model.carryOverPrompt {
                    CarryOverOfferRow(model: model, prompt: prompt)
                }
                ProfileGrid {
                    ForEach(model.arrangements) { item in
                        ProfileCard(model: model, item: item)
                    }
                    NewProfileCard(model: model)
                }
                .registerFrame("profiles.cards")
                if !model.lastMissing.isEmpty {
                    MissingWindowsList(model: model)
                        .transition(.opacity)
                }
                Rectangle()
                    .fill(Palette.hairline)
                    .frame(height: 1)
                AutoRestoreSwitch(model: model)
            }
        }
        .motion(Motion.appear, value: model.lastMissing.isEmpty)
        .accessibilityElement(children: .contain)
        .registerFrame("profiles.block")
    }
}

// MARK: - Заголовок

/// «Профили», строка выбранного профиля и — справа сверху, при любой длине строки — «Запомнить» и «Вернуть».
private struct ProfilesHeader: View {
    let model: AppModel

    var body: some View {
        let line = model.profileStatus
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                SectionTitle(text: "Профили")
                ProfileStatusRow(model: model, line: line)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if model.activeArrangement != nil {
                HStack(alignment: .center, spacing: 10) {
                    HeroButton(
                        model: model, command: .remember, title: "Запомнить", symbol: PanoIcon.remember, activity: .remembering)
                    // Синяя — когда что-то не так; но если у полосы над блоком своя главная кнопка («Спрятать», «Выдать доступ…»),
                    // синяя на странице одна — её.
                    HeroButton(
                        model: model, command: .restore, title: "Вернуть", symbol: PanoIcon.restore, activity: .restoringAll,
                        prominent: line.wantsReturn && model.systemBanner?.primary == nil)
                        // Мышь над «Вернуть»: схема ниже показывает, куда встанут окна (через короткую паузу — пролёт мимо не опрашивает).
                        .onHover { inside in
                            if inside { model.beginReturnPreview() } else { model.endReturnPreview() }
                        }
                }
                .fixedSize()
            }
        }
    }
}

/// «● Включён «Работа» · всё на месте»; профилей нет — «● У этих мониторов пока нет профилей». Когда строка говорит о возврате и его
/// можно отменить (а списка «Не вернула» нет — у него своя «Отменить»), — тихое «· Отменить» в конце.
private struct ProfileStatusRow: View {
    let model: AppModel
    let line: ProfileStatusLine

    var body: some View {
        let undo = model.presentation.offersUndo && model.lastMissing.isEmpty && (model.availability.undo || model.activity == .undoing)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "circle.fill")
                .font(.system(size: 8))
                .foregroundStyle(line.tone.palette)
                .accessibilityHidden(true)
            Text(line.text)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
            if undo {
                Text("·")
                    .font(.system(size: 13))
                    .foregroundStyle(.tertiary)
                UndoLink(model: model, size: 13, frameID: "action.undo")
            }
        }
        .registerFrame("profiles.status")
    }
}

// MARK: - Профили прежних мониторов

/// «От прежних мониторов остались «Первая» и «Вторая»» / «Взять их сюда? Окна встанут на те же места.» — «Взять» и «Не нужно». Решение —
/// навсегда; пока предлагается, своих профилей у этих мониторов нет.
private struct CarryOverOfferRow: View {
    let model: AppModel
    let prompt: CarryOverPrompt

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(prompt.title)
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(prompt.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            HStack(spacing: 8) {
                Button(model.callToActionTitle(prompt.take)) { model.perform(prompt.take.command) }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.activity != nil || !model.canCarryOver)
                    .help(model.carryOverHint ?? "Профили встанут на эти мониторы — окна не сдвинутся")
                    .registerFrame("profiles.offer.take")
                Button(model.callToActionTitle(prompt.decline)) { model.perform(prompt.decline.command) }
                    .buttonStyle(.bordered)
                    .disabled(model.activity != nil)
                    .help("Больше не предлагать — профили прежних мониторов останутся у них")
                    .registerFrame("profiles.offer.decline")
            }
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(shape.fill(Color.accentColor.opacity(0.08)))
        .overlay(shape.strokeBorder(Color.accentColor.opacity(0.22), lineWidth: 1).allowsHitTesting(false))
        .registerFrame("profiles.offer")
    }
}

// MARK: - «Не вернула N окон»

/// Какие окна «Вернуть» не поставил и почему: значок и имя программы из системы, сколько окон, если больше одного, и причина словами — что
/// будет дальше. Внизу — «Отменить — поставить окна, как было до «Вернуть»»; список сворачивается «Скрыть».
private struct MissingWindowsList: View {
    let model: AppModel

    var body: some View {
        let rows = MissingWindowsPresenter.rows(model.lastMissing, autoRestore: model.settings.autoRestore)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(MissingWindowsPresenter.title(model.lastMissing) ?? "")
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button { model.dismissLastMissing() } label: {
                    Text(MissingWindowsPresenter.hide)
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(QuietLinkButtonStyle())
                .help("Свернуть список")
                .registerFrame("missing.hide")
            }
            .padding(.bottom, 4)
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Rectangle().fill(Palette.hairline).frame(height: 1).padding(.leading, 34)
                }
                MissingWindowLine(row: row, icons: model.icons)
            }
            undo
                .padding(.top, 8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .insetSurface(cornerRadius: 12)
        .accessibilityElement(children: .contain)
        .registerFrame("missing.list")
    }

    private var undo: some View {
        let busy = model.activity == .undoing
        let enabled = model.availability.undo && (model.activity == nil || busy)
        return Button { model.perform(.undo) } label: {
            Text(busy ? Activity.undoing.title : MissingWindowsPresenter.undo)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(enabled ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(enabled ? "Вернуть окна, как стояли до этого возврата" : "Отменять нечего")
        .registerFrame("missing.undo")
    }
}

/// Строка списка: настоящий значок программы, имя («Программа», если система его не знает), «· 2 окна» и «— причина».
private struct MissingWindowLine: View {
    let row: MissingWindowRow
    let icons: any AppIconProviding

    var body: some View {
        let name = MissingWindowsPresenter.appName(icons.name(forBundleID: row.bundleID))
        let count = row.count.map { " · \($0)" } ?? ""
        HStack(alignment: .center, spacing: 10) {
            AppIconView(bundleID: row.bundleID, size: 24, icons: icons)
                .registerFrame("missing.icon.\(row.id)")
            Text("\(Text(name).fontWeight(.semibold).foregroundStyle(.primary))\(Text(count + " — " + row.reason).foregroundStyle(.secondary))")
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name)\(count): \(row.reason)")
        .registerFrame("missing.row.\(row.id)")
    }
}
