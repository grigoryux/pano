import CoreGraphics
import Foundation
import Testing
@testable import MonitorFeatures

// «Что изменится» заранее говорит, как «Вернуть» поставит мониторы: постоянная запись меняет настройки macOS, и владелец
// должен узнать об этом до нажатия, а не из журнала после (лестница приёмки, ступень L3). Мониторы — словами, без координат.

@Suite("«Что изменится»: мониторы словами, насовсем или только до выхода из системы")
struct PersistenceLineTests {
    @Test("Постоянная запись названа «насовсем»; только до выхода из системы — с причиной по именам: кого нет, кто лишний")
    func lines() {
        let permanent = PreviewPresenter.persistenceLine(.permanent)
        #expect(permanent.text == "«Вернуть» поставит мониторы насовсем: macOS запомнит их положение для этого набора", "\(permanent.text)")
        #expect(permanent.symbol == "internaldrive" && permanent.tone == .neutral)

        let session = PreviewPresenter.persistenceLine(.session)
        #expect(session.text == "«Вернуть» поставит мониторы только до выхода из системы: набор мониторов не совсем такой, как запомнен",
                "причина не названа — общими словами, без скобок: \(session.text)")
        #expect(session.symbol == "clock" && session.tone == .neutral)

        func reason(_ reasons: [LayoutDiff.SessionReason]) -> String {
            PreviewPresenter.persistenceLine(.session, reasons: reasons).text
        }
        #expect(reason([.missing(["TriFold-R"])]) == "«Вернуть» поставит мониторы только до выхода из системы: не подключён TriFold-R")
        #expect(reason([.extra(["LG TV"])]) == "«Вернуть» поставит мониторы только до выхода из системы: подключён лишний монитор — LG TV")
        #expect(reason([.missing(["TriFold-L", "TriFold-R"]), .extra(["LG TV", "Dell"])])
                == "«Вернуть» поставит мониторы только до выхода из системы: не подключены TriFold-L и TriFold-R; подключены лишние мониторы — LG TV и Dell")
        #expect(reason([.uncertain]) == "«Вернуть» поставит мониторы только до выхода из системы: одинаковые мониторы не различить наверняка")
        #expect(PreviewPresenter.persistenceLine(.permanent, reasons: [.missing(["TriFold-R"])]).text == permanent.text, "насовсем — причин нет")
    }

    @Test("Разница без сведений о способе записи способа не обещает; заготовка «поменялись местами» — запись насовсем")
    func unknownByDefault() {
        #expect(LayoutDiff(changes: []).persistence == nil)
        #expect(LayoutDiff(changes: []).sessionReasons.isEmpty)
        #expect(MonitorFixtures.swappedDiff.persistence == .permanent)
        #expect(LayoutDiff(changes: [], persistence: .session).persistence == .session)
    }

    @Test("Сдвиг — направлением, без координат: «правее», «левее и выше»; разрешение и «не подключён» — словами")
    func changeTexts() {
        func move(_ from: CGPoint, _ to: CGPoint) -> String {
            LayoutDiff.Change(slot: "правая", name: "TriFold-R", kind: .move(from: from, to: to)).text
        }
        #expect(move(CGPoint(x: 2056, y: -1421), CGPoint(x: 2100, y: -1421)) == "TriFold-R встанет правее")
        #expect(move(CGPoint(x: 2056, y: -1421), CGPoint(x: 0, y: -1900)) == "TriFold-R встанет левее и выше")
        #expect(move(CGPoint(x: 2056, y: -1421), CGPoint(x: 2056, y: -1397)) == "TriFold-R встанет ниже")
        #expect(move(CGPoint(x: 8, y: -1280), CGPoint(x: -2048, y: -1281)) == "TriFold-R встанет левее", "сдвиг на точку по другой оси не называется")
        let resize = LayoutDiff.Change(
            slot: "левая", name: "TriFold-L", kind: .resize(from: CGSize(width: 1600, height: 1000), to: CGSize(width: 2048, height: 1280)))
        #expect(resize.text == "TriFold-L: разрешение 1600×1000 сменится на 2048×1280")
        #expect(LayoutDiff.Change(slot: "правая", name: "TriFold-R", kind: .missing).text == "TriFold-R не подключён — пропущу его")
        for change in MonitorFixtures.swappedDiff.changes {
            #expect(change.text.range(of: #"[(\d−]"#, options: .regularExpression) == nil, "без координат: \(change.text)")
        }
    }

    @Test("Раздел «Мониторы»: пара, поменявшаяся местами, — одной строкой; остальное — по строке; внизу — как запишется")
    func layoutLines() {
        let swapped = PreviewPresenter.layoutLines(MonitorFixtures.swappedDiff)
        #expect(swapped.map(\.text) == [
            "TriFold-L и TriFold-M поменяются местами",
            "«Вернуть» поставит мониторы насовсем: macOS запомнит их положение для этого набора",
        ])
        #expect(swapped.map(\.id) == [0, 1] && swapped.first?.symbol == "arrow.left.arrow.right" && swapped.first?.tone == .progress)

        let right = LayoutDiff.Change(slot: "правая", name: "TriFold-R", kind: .move(from: CGPoint(x: 2056, y: -1421), to: CGPoint(x: 2056, y: -1397)))
        let missing = LayoutDiff.Change(slot: "ноутбук", name: "Экран ноутбука", kind: .missing)
        let mixed = PreviewPresenter.layoutLines(LayoutDiff(
            changes: MonitorFixtures.swappedDiff.changes + [right, missing], persistence: .session, sessionReasons: [.missing(["Экран ноутбука"])]))
        #expect(mixed.map(\.text) == [
            "TriFold-L и TriFold-M поменяются местами",
            "TriFold-R встанет ниже",
            "Экран ноутбука не подключён — пропущу его",
            "«Вернуть» поставит мониторы только до выхода из системы: не подключён Экран ноутбука",
        ])
        #expect(mixed.map(\.tone) == [.progress, .progress, .neutral, .neutral])

        // Два сдвига в одну сторону — не обмен: каждый своей строкой.
        let both = LayoutDiff(changes: [
            LayoutDiff.Change(slot: "левая", name: "TriFold-L", kind: .move(from: CGPoint(x: -2048, y: -1280), to: CGPoint(x: -2000, y: -1280))),
            LayoutDiff.Change(slot: "средняя", name: "TriFold-M", kind: .move(from: CGPoint(x: 0, y: -1280), to: CGPoint(x: 48, y: -1280))),
        ])
        #expect(PreviewPresenter.layoutLines(both).map(\.text) == ["TriFold-L встанет правее", "TriFold-M встанет правее"])

        let calm = PreviewPresenter.layoutLines(LayoutDiff(changes: [], persistence: .permanent))
        #expect(calm.map(\.text) == ["Мониторы уже на местах — менять нечего"] && calm.map(\.tone) == [.good])
    }
}
