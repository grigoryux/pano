import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Макет стола — главное на странице: мониторы стоят прямо на стекле окна, без подложки и заголовка (что это, видно по нему самому), и
// занимают всю свободную высоту: окно выше — мониторы крупнее. Пока мышь над «Вернуть», окна макета стоят там, куда их вернут.
// Под ним — строка: что значит оранжевое, сколько мониторов подключено, что «Вернуть» сделает с мониторами. Место под неё есть всегда —
// иначе макет вздрагивал бы от каждого наведения.
// ═══════════════════════════════════════════════════════════════════════════════

struct DeskStage: View {
    let model: AppModel

    /// Ниже макет не ужимается — тогда страница прокручивается.
    static let minHeight: CGFloat = 230

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            MonitorsCanvas(
                canvas: model.canvas, now: model.now, icons: model.icons, wallpapers: model.wallpapers, dimming: model.settings.dimming,
                limits: Self.minHeight...(.infinity), unrecognized: model.unrecognizedSlot, viewedDesktops: model.viewedDesktops,
                returning: model.stageShowsReturned, showsPlaces: model.preview != nil && model.stageReturn != .working,
                onDropGhost: { id, placement in model.dropGhost(id, at: placement) }
            )
            DeskFooter(model: model)
        }
        // Окно выше, чем нужно макету, — макет посередине свободного места.
        .frame(maxHeight: .infinity)
        .motion(Motion.appear, value: model.preview)
        .registerFrame("desk.stage")
    }
}

/// Строка под макетом.
struct DeskFooter: View {
    let model: AppModel

    var body: some View {
        // Пока возврат идёт, рамки гаснут одна за другой, и о них говорит крупная строка: подпись мельтешила бы.
        let misplaced = model.stageReturn == .working ? 0 : model.canvas.desks.misplacedOnOpenDesktops
        let previewing = model.stageShowsReturned
        let layout = model.preview?.layout.flatMap { $0.isEmpty ? nil : PreviewPresenter.layoutLines($0) } ?? []
        FlowLayout(spacing: 18, lineSpacing: 3) {
            if let count = screensCount {
                HintLine(text: count, symbol: PanoIcon.externalDisplay)
                    .registerFrame("desk.screensCount")
            }
            if misplaced > 0, previewing || !model.headline.explainsRings {
                // Окна в оранжевой рамке: сохранённое место этих окон другое, чем нынешнее (только открытые столы — до окон неоткрытого
                // «Вернуть» не дотянется). Наверху крупно «2 окна не на месте» — рамки понятны и так, подпись была бы повтором; нужна она,
                // когда наверху о другом («Ждём TriFold-R»). Значок — та же рамка, что на макете (точка читалась как индикатор записи).
                HintLine(text: Self.misplacedHint(misplaced, preview: previewing), symbol: "square", tone: Palette.orange)
                    .registerFrame("desk.misplacedHint")
            }
            ForEach(layout) { line in
                HintLine(text: line.text, symbol: line.symbol, tone: line.tone.palette)
            }
        }
        .frame(minHeight: 15, alignment: .topLeading)
    }

    /// «Подключено 3 из 4 мониторов» — когда не все на месте, а крупная строка наверху об этом не говорит (ждём монитор, неполный набор).
    private var screensCount: String? {
        let canvas = model.canvas
        guard !Self.statusSaysWaiting(model.status), !canvas.monitors.isEmpty, canvas.connectedCount < canvas.monitors.count else {
            return nil
        }
        return "Подключено \(RussianText.monitorsOutOf(canvas.connectedCount, canvas.monitors.count))"
    }

    /// Ждём монитор или набор неполный — сколько подключено, уже сказано крупно наверху.
    static func statusSaysWaiting(_ status: RestoreStatus) -> Bool {
        switch status {
        case .assembling, .incompleteSet: true
        default: false
        }
    }

    /// Что значит оранжевое на макете; пока мышь над «Вернуть», окна в оранжевом уже стоят на своих местах.
    static func misplacedHint(_ count: Int, preview: Bool) -> String {
        guard preview else { return "Оранжевая рамка — окно не на месте" }
        return RussianText.plural(count, one: "Так встанет окно", few: "Так встанут окна", many: "Так встанут окна")
    }
}
