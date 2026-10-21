import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorDisplays

// Экран сменил размер — соседи переставлены так, чтобы стоять, кто где стоял относительно кого (тот же край, то же выравнивание), а
// расстановка осталась допустимой: главный в (0, 0), без зазоров и перекрытий. Иначе macOS сама «поправит» и экраны разъедутся.

@Suite("Разрешение экрана: расстановка после смены размера")
struct ModeRelayoutTests {
    /// Расстановка владельца (замер 19.10): встроенный в (0, 0), средняя над ним, левая слева от средней, правая справа от встроенного.
    private let owner: [SlotID: CGRect] = [
        "ноутбук": CGRect(x: 0, y: 0, width: 2056, height: 1329),
        "средняя": CGRect(x: 0, y: -1280, width: 2048, height: 1280),
        "левая": CGRect(x: -2048, y: -1280, width: 2048, height: 1280),
        "правая": CGRect(x: 2056, y: -1421, width: 2560, height: 1600),
    ]

    /// Сохранённая раскладка владельца (`layouts.json` 21.10.2026 08:11, только чтение): правая теперь на (2056, −1516) и касается
    /// встроенного отрезком всего в 84 пт.
    private let ownerSaved: [SlotID: CGRect] = [
        "ноутбук": CGRect(x: 0, y: 0, width: 2056, height: 1329),
        "средняя": CGRect(x: 0, y: -1280, width: 2048, height: 1280),
        "левая": CGRect(x: -2048, y: -1280, width: 2048, height: 1280),
        "правая": CGRect(x: 2056, y: -1516, width: 2560, height: 1600),
    ]

    private func arrange(_ rects: [SlotID: CGRect], _ slot: SlotID, _ width: Int, _ height: Int) throws -> [SlotID: CGRect] {
        try ModeRelayout.arrange(rects, resizing: slot, to: CGSize(width: width, height: height)).get()
    }

    private func isValid(_ rects: [SlotID: CGRect]) -> Bool { ModeRelayout.validate(rects) == nil }

    @Test("Правая стала меньше (2560×1600 → 1920×1200): остаётся справа от встроенного и касается его тем же отрезком снизу")
    func rightShrinks() throws {
        let result = try arrange(owner, "правая", 1920, 1200)
        #expect(result["правая"] == CGRect(x: 2056, y: -1021, width: 1920, height: 1200))
        for slot in ["ноутбук", "средняя", "левая"] as [SlotID] { #expect(result[slot] == owner[slot], "\(slot) не двигается") }
        #expect(isValid(result))
    }

    @Test("Главный (встроенный) стал меньше: остаётся в (0, 0); средняя и левая на местах; правая придвинута к средней, а не налезает на неё")
    func mainShrinks() throws {
        let result = try arrange(owner, "ноутбук", 1728, 1117)
        #expect(result["ноутбук"] == CGRect(x: 0, y: 0, width: 1728, height: 1117))
        #expect(result["средняя"] == owner["средняя"] && result["левая"] == owner["левая"])
        #expect(result["правая"] == CGRect(x: 2048, y: -1421, width: 2560, height: 1600), "\(result["правая"] as Any)")
        #expect(isValid(result))
    }

    @Test("Главный стал больше: правая уходит к его новому правому краю, остальные на местах")
    func mainGrows() throws {
        let result = try arrange(owner, "ноутбук", 3456, 2234)
        #expect(result["ноутбук"]?.origin == .zero)
        #expect(result["правая"] == CGRect(x: 3456, y: -1421, width: 2560, height: 1600))
        #expect(result["средняя"] == owner["средняя"] && result["левая"] == owner["левая"])
        #expect(isValid(result))
    }

    @Test("Средняя выросла (2048×1280 → 2560×1600): стоит над встроенным с того же края; левая на месте (низ средней не сдвинулся); правая отодвинута вправо")
    func middleGrows() throws {
        let result = try arrange(owner, "средняя", 2560, 1600)
        #expect(result["средняя"] == CGRect(x: 0, y: -1600, width: 2560, height: 1600))
        #expect(result["левая"] == owner["левая"], "левая была выровнена со средней с обоих концов — держится её низа, который не сдвинулся")
        #expect(result["правая"] == CGRect(x: 2560, y: -1421, width: 2560, height: 1600), "правая не налезает на среднюю")
        #expect(result["ноутбук"] == owner["ноутбук"])
        #expect(isValid(result))
    }

    @Test("Левая стала меньше и больше: её правый край остаётся у средней, верх — по верху средней")
    func leftResizes() throws {
        let smaller = try arrange(owner, "левая", 1920, 1200)
        #expect(smaller["левая"] == CGRect(x: -1920, y: -1280, width: 1920, height: 1200))
        let bigger = try arrange(owner, "левая", 2560, 1600)
        #expect(bigger["левая"] == CGRect(x: -2560, y: -1280, width: 2560, height: 1600))
        #expect(isValid(smaller) && isValid(bigger))
        #expect(smaller["средняя"] == owner["средняя"] && bigger["правая"] == owner["правая"])
    }

    @Test("Ряд из трёх, главный посередине: вырос — правый сосед сдвинут вправо; выровненный по низу остаётся по низу, по середине — по середине")
    func rowAlignmentsKept() throws {
        let row: [SlotID: CGRect] = [
            "главный": CGRect(x: 0, y: 0, width: 1920, height: 1080),
            "справа низ": CGRect(x: 1920, y: 80, width: 1280, height: 1000),  // выровнен по низу (1080)
            "слева середина": CGRect(x: -1600, y: 140, width: 1600, height: 800),  // по середине (540)
        ]
        let result = try arrange(row, "главный", 2560, 1440)
        #expect(result["главный"] == CGRect(x: 0, y: 0, width: 2560, height: 1440))
        #expect(result["справа низ"] == CGRect(x: 2560, y: 440, width: 1280, height: 1000), "по низу: 1440 − 1000")
        #expect(result["слева середина"] == CGRect(x: -1600, y: 320, width: 1600, height: 800), "по середине: 720 − 400")
        #expect(isValid(result))
    }

    @Test("Экран под главным: главный стал выше — нижний опустился; нижний стал шире — остался под главным, выровнен по левому краю")
    func belowFollows() throws {
        let stack: [SlotID: CGRect] = [
            "главный": CGRect(x: 0, y: 0, width: 2560, height: 1440),
            "снизу": CGRect(x: 0, y: 1440, width: 1728, height: 1117),
        ]
        let result = try arrange(stack, "главный", 2560, 1600)
        #expect(result["снизу"] == CGRect(x: 0, y: 1600, width: 1728, height: 1117))
        let wider = try arrange(stack, "снизу", 3456, 2234)
        #expect(wider["снизу"] == CGRect(x: 0, y: 1440, width: 3456, height: 2234))
        #expect(isValid(result) && isValid(wider))
    }

    @Test("Ноутбук под внешним, по середине: внешний стал уже — ноутбук по-прежнему по середине и касается")
    func centeredBelow() throws {
        let stack: [SlotID: CGRect] = [
            "внешний": CGRect(x: 0, y: 0, width: 2560, height: 1440),
            "ноутбук": CGRect(x: 416, y: 1440, width: 1728, height: 1117),  // середина 1280 = середина внешнего
        ]
        let result = try arrange(stack, "внешний", 1920, 1080)
        #expect(result["ноутбук"] == CGRect(x: 96, y: 1080, width: 1728, height: 1117), "середина 960")
        #expect(isValid(result))
    }

    @Test("Каждый вариант каждого экрана владельца даёт допустимую расстановку с главным в (0, 0)")
    func everyOwnerOptionIsValid() throws {
        let catalogs: [SlotID: ([CatalogMode], ModeSpec)] = [
            "левая": (ModeFixture.panelLM, ModeFixture.currentLM), "средняя": (ModeFixture.panelLM, ModeFixture.currentLM),
            "правая": (ModeFixture.panelR, ModeFixture.currentR), "ноутбук": (ModeFixture.builtin, ModeFixture.currentBuiltin),
        ]
        var checked = 0
        for (slot, (catalog, current)) in catalogs {
            for choice in ModeChoices.build(catalog: catalog, current: current) {
                let result = try arrange(owner, slot, choice.spec.width, choice.spec.height)
                #expect(isValid(result), "\(slot) \(choice.id): \(ModeRelayout.validate(result) ?? "")")
                #expect(result["ноутбук"]?.origin == .zero, "главный остаётся в (0, 0): \(slot) \(choice.id)")
                #expect(result[slot]?.size == CGSize(width: choice.spec.width, height: choice.spec.height))
                checked += 1
            }
        }
        #expect(checked == 17 + 17 + 22 + 22)
    }

    @Test("Средняя стала меньше (до 1280×800 «по умолчанию», 1920×1200): левая остаётся на месте, а не уезжает вниз на ноутбук")
    func middleShrinksLeftStays() throws {
        for (width, height) in [(1280, 800), (1920, 1200), (1600, 1000)] {
            let result = try arrange(ownerSaved, "средняя", width, height)
            #expect(result["средняя"] == CGRect(x: 0, y: -CGFloat(height), width: CGFloat(width), height: CGFloat(height)), "\(width)×\(height)")
            #expect(result["левая"] == ownerSaved["левая"], "\(width)×\(height): левая уехала в \(result["левая"].map { "\($0)" } ?? "—")")
            #expect(isValid(result))
        }
    }

    @Test("Выровнен с обоих концов: сдвинулся низ соседа, верх на месте — держится верха; сдвинулись оба — по верху")
    func bothEndsAlignedKeepsTheStillEdge() throws {
        let row: [SlotID: CGRect] = [
            "главный": CGRect(x: 0, y: 0, width: 1920, height: 1080),
            "справа": CGRect(x: 1920, y: 0, width: 1920, height: 1080),  // выровнен с обоих концов
        ]
        let taller = try arrange(row, "главный", 2560, 1440)  // верх главного на месте (0), низ опустился
        #expect(taller["справа"] == CGRect(x: 2560, y: 0, width: 1920, height: 1080))
        let stack: [SlotID: CGRect] = [
            "главный": CGRect(x: 0, y: 0, width: 1920, height: 1080),
            "над": CGRect(x: 0, y: -1080, width: 1920, height: 1080),
            "слева от верхнего": CGRect(x: -1920, y: -1080, width: 1920, height: 1080),  // с обоих концов со «над»
        ]
        let shorter = try arrange(stack, "над", 1920, 800)  // у «над» низ на месте (0), верх опустился
        #expect(shorter["слева от верхнего"] == stack["слева от верхнего"], "держится низа «над»")
        #expect(isValid(taller) && isValid(shorter))
    }

    @Test("Сохранённая раскладка владельца (правая касается встроенного на 84 пт): каждый вариант каждого экрана — без наложений, связно, главный в (0, 0)")
    func everyOptionOnOwnersSavedLayout() throws {
        let catalogs: [SlotID: ([CatalogMode], ModeSpec)] = [
            "левая": (ModeFixture.panelLM, ModeFixture.currentLM), "средняя": (ModeFixture.panelLM, ModeFixture.currentLM),
            "правая": (ModeFixture.panelR, ModeFixture.currentR), "ноутбук": (ModeFixture.builtin, ModeFixture.currentBuiltin),
        ]
        var checked = 0
        for (slot, (catalog, current)) in catalogs {
            for choice in ModeChoices.build(catalog: catalog, current: current) {
                let result = try arrange(ownerSaved, slot, choice.spec.width, choice.spec.height)
                #expect(isValid(result), "\(slot) \(choice.id): \(ModeRelayout.validate(result) ?? "")")
                #expect(result["ноутбук"]?.origin == .zero, "\(slot) \(choice.id)")
                if slot == "средняя" { #expect(result["левая"] == ownerSaved["левая"], "средняя \(choice.id): левая на месте") }
                checked += 1
            }
        }
        #expect(checked == 17 + 17 + 22 + 22)
        let rightSmaller = try arrange(ownerSaved, "правая", 1920, 1200)
        #expect(rightSmaller["правая"] == CGRect(x: 2056, y: -1116, width: 1920, height: 1200), "касается встроенного тем же отрезком в 84 пт")
    }

    @Test("Правая туда и обратно (2560×1600 → 1920×1200 → 2560×1600): снова на прежнем месте, не съезжает вниз")
    func rightRoundTrip() throws {
        let smaller = try arrange(owner, "правая", 1920, 1200)
        #expect(try arrange(smaller, "правая", 2560, 1600) == owner)
    }

    @Test("Экран шире соседа с обеих сторон сильно уменьшился: всё равно касается соседа, а не повисает в стороне")
    func coveringNeighbourStillTouches() throws {
        let rects: [SlotID: CGRect] = [
            "главный": CGRect(x: 0, y: 0, width: 1000, height: 600),
            "сверху": CGRect(x: -200, y: -800, width: 3200, height: 800),  // шире главного с обеих сторон, середина сильно правее
        ]
        let result = try arrange(rects, "сверху", 300, 200)
        let top = try #require(result["сверху"])
        #expect(top == CGRect(x: 700, y: -200, width: 300, height: 200), "касается главного сверху тем краем, куда был сдвинут: \(top)")
        #expect(isValid(result))
    }

    @Test("Размер не изменился — все экраны точно на своих местах")
    func sameSizeIsIdentity() throws {
        for slot in owner.keys {
            #expect(try arrange(owner, slot, Int(owner[slot]!.width), Int(owner[slot]!.height)) == owner)
        }
    }

    @Test("Недопустимая сохранённая раскладка и чужое место — отказ, а не догадка")
    func invalidInput() {
        var gap = owner
        gap["правая"] = CGRect(x: 2100, y: -1421, width: 2560, height: 1600)
        guard case .failure(.invalidLayout) = ModeRelayout.arrange(gap, resizing: "правая", to: CGSize(width: 1920, height: 1200)) else {
            Issue.record("зазор в сохранённой раскладке — отказ")
            return
        }
        #expect(ModeRelayout.arrange(owner, resizing: "телевизор", to: CGSize(width: 1920, height: 1080)) == .failure(.unknownSlot))
    }
}
