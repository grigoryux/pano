import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

/// Копии расстановок прежнего набора экранов для нового («Перенести»): номера, выбранная и столы записей.
@Suite("Перенос расстановок: копии")
struct ArrangementCopiesTests {
    private let t0 = Date(timeIntervalSince1970: 1_760_000_000)
    private static let laptopDesk = "B1-0000"
    private static let oldLeftDesk = "L1-0000"
    private static let newLeftDesk = "NL1-0000"

    /// Запись окна на месте `slot` со столом `desktop` (поля, которые копия обязана сохранить, — не по умолчанию).
    private func record(_ title: String, slot: SlotID, desktop: String?, ordinal: Int = 0) -> WindowRecord {
        var record = Fixture.record(
            "com.example.notes", title: title, volatile: true, docURL: "file:///\(title).txt", ordinal: ordinal, slot: slot,
            frame: Fixture.frame(on: slot, x: 100 + CGFloat(ordinal) * 40, y: 80, width: 700, height: 500), minimized: ordinal == 2,
            lastSeen: t0.addingTimeInterval(-3_600))
        record.desktopID = desktop
        return record
    }

    /// Прежний набор: «Первая» (ноутбук и левая) и «Вторая» (левая и средняя); выбрана «Вторая».
    private func oldSet() -> WindowProfile {
        var profile = WindowProfile(fingerprint: "set-old")
        profile.addArrangement(named: "Первая", records: [
            record("Один", slot: Fixture.laptop, desktop: Self.laptopDesk),
            record("Два", slot: Fixture.left, desktop: Self.oldLeftDesk, ordinal: 1),
        ], at: t0, id: "pinned-old")
        profile.addArrangement(named: "Вторая", records: [
            record("Три", slot: Fixture.left, desktop: nil, ordinal: 2),
            record("Четыре", slot: Fixture.middle, desktop: "M1-0000", ordinal: 3),
        ], at: t0.addingTimeInterval(60), id: "second-old")
        return profile
    }

    /// Новые панели: у ноутбука свой стол и слитые в него столы прежних панелей (так делает macOS после отключения), у новой левой — свой.
    private func layout(source: DesktopSourceKind = .exact, shared: Bool = false) -> DesktopLayout {
        DesktopLayout(source: source, screens: [
            .init(slot: Fixture.laptop, desktops: [
                .init(id: Self.laptopDesk, number: 1, isCurrent: true), .init(id: Self.oldLeftDesk, number: 2), .init(id: "M1-0000", number: 3),
            ]),
            .init(slot: Fixture.left, desktops: [.init(id: Self.newLeftDesk, number: 1, isCurrent: true)]),
            .init(slot: Fixture.middle, desktops: [.init(id: "NM1-0000", number: 1, isCurrent: true)]),
        ], sharedAcrossScreens: shared)
    }

    /// Номера по порядку: «копия-1», «копия-2»…; номера записей — тоже по порядку.
    private func copies(of source: WindowProfile, selecting wanted: String? = nil, layout: DesktopLayout) -> ArrangementCopies.Copies {
        var nextArrangement = 0
        var nextRecord: UInt8 = 0
        return ArrangementCopies.copies(
            of: source, selecting: wanted, layout: layout,
            makeArrangementID: {
                nextArrangement += 1
                return "копия-\(nextArrangement)"
            },
            makeRecordID: {
                nextRecord += 1
                return UUID(uuid: (nextRecord, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
            })
    }

    @Test("Копии независимы: новые номера у расстановок и записей; имена, время, места и доли, заголовок, документ, порядок, «свёрнуто», «видели» — как были; прежний набор не тронут")
    func copiesAreIndependent() {
        let source = oldSet()
        let before = source
        let result = copies(of: source, layout: layout())
        #expect(result.arrangements.map(\.id) == ["копия-1", "копия-2"])
        #expect(result.arrangements.map(\.name) == ["Первая", "Вторая"])
        #expect(result.arrangements.map(\.savedAt) == source.arrangements.map(\.savedAt))
        #expect(result.records == 4)
        let oldIDs = Set(source.arrangements.flatMap { $0.records.map(\.id) })
        let newIDs = result.arrangements.flatMap { $0.records.map(\.id) }
        #expect(Set(newIDs).count == 4 && Set(newIDs).isDisjoint(with: oldIDs), "у записей свои номера")
        for (copy, original) in zip(result.arrangements, source.arrangements) {
            for (new, old) in zip(copy.records, original.records) {
                var same = new
                same.id = old.id
                same.desktopID = old.desktopID
                #expect(same == old, "кроме номера и стола — то же самое: \(old.title)")
            }
        }
        #expect(source == before, "прежний набор не меняется")
    }

    @Test("Без просьбы выбранной становится копия выбранной у прежнего набора")
    func selectionFollowsTheSource() {
        let result = copies(of: oldSet(), layout: layout())
        #expect(result.activeID == "копия-2", "у прежнего выбрана «Вторая»")
    }

    @Test("Нажатая капсула: выбранной становится копия той, что просили; незнакомая просьба — как без неё")
    func selectionFollowsTheRequest() {
        #expect(copies(of: oldSet(), selecting: "pinned-old", layout: layout()).activeID == "копия-1")
        #expect(copies(of: oldSet(), selecting: "нет-такой", layout: layout()).activeID == "копия-2")
    }

    @Test("Стол остаётся, только если точный источник отдаёт его тому же месту: стол ноутбука — да; стол прежней левой, слитый в ноутбук, — нет; неизвестный — нет; без стола — без стола")
    func desktopKeptOnlyWhenTheSameScreenOwnsIt() {
        let result = copies(of: oldSet(), layout: layout())
        let desks = result.arrangements.flatMap { $0.records.map(\.desktopID) }
        #expect(desks == [Self.laptopDesk, nil, nil, nil], "\(desks)")
        #expect(result.desktopsKept == 1 && result.desktopsDropped == 2, "запись без стола не считается: \(result)")
        #expect(ArrangementCopies.desktop(Self.newLeftDesk, slot: Fixture.left, layout: layout()) == Self.newLeftDesk)
        #expect(ArrangementCopies.desktop(Self.newLeftDesk, slot: Fixture.middle, layout: layout()) == nil, "стол чужого места")
        #expect(ArrangementCopies.desktop("нет-такого", slot: Fixture.laptop, layout: layout()) == nil)
    }

    @Test("Источник столов не точный (файл настроек, нет источника): все столы сбрасываются")
    func desktopsDroppedWithoutTheExactSource() {
        for source in [DesktopSourceKind.file, .none] {
            let result = copies(of: oldSet(), layout: layout(source: source))
            #expect(result.arrangements.flatMap { $0.records.compactMap(\.desktopID) }.isEmpty, "\(source)")
            #expect(result.desktopsKept == 0 && result.desktopsDropped == 3)
        }
    }

    @Test("Одни столы на все экраны: стол остаётся, если он есть (на каком экране — не важно), иначе сбрасывается")
    func sharedSpacesKeepExistingDesktops() {
        let shared = layout(shared: true)
        #expect(ArrangementCopies.desktop(Self.oldLeftDesk, slot: Fixture.left, layout: shared) == Self.oldLeftDesk)
        #expect(ArrangementCopies.desktop("нет-такого", slot: Fixture.left, layout: shared) == nil)
        let result = copies(of: oldSet(), layout: shared)
        #expect(result.arrangements.flatMap { $0.records.map(\.desktopID) } == [Self.laptopDesk, Self.oldLeftDesk, nil, "M1-0000"])
        #expect(result.desktopsKept == 3 && result.desktopsDropped == 0)
    }
}
