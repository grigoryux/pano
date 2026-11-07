import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorDisplays

// Варианты разрешения, которые видит владелец на карточке экрана: по одному на размер в точках, чёткий раньше, частота — нынешняя или
// наибольшая, «сейчас» и «по умолчанию» — ровно по одному. Каталоги — настоящие, сняты с экранов владельца 21.10.2026.

@Suite("Разрешение экрана: варианты из каталога режимов")
struct ModeChoicesTests {
    private func sizes(_ choices: [ModeChoice]) -> [String] { choices.map(\.id) }

    @Test("Панели TriFold-L/M: 20 годных режимов — 17 вариантов, по одному на размер, от большего к меньшему")
    func panelOneChoicePerSize() {
        let choices = ModeChoices.build(catalog: ModeFixture.panelLM, current: ModeFixture.currentLM)
        #expect(choices.count == 17)
        #expect(Set(sizes(choices)).count == choices.count, "один размер — один вариант")
        #expect(sizes(choices) == [
            "2560x1600", "2048x1280", "1920x1200", "1920x1080", "1600x1200", "1600x1000", "1344x1008", "1344x840", "1280x960", "1280x800",
            "1280x720", "1024x768", "1024x640", "960x600", "960x540", "800x600", "800x500",
        ])
        let widths = choices.map(\.spec.width)
        #expect(widths == widths.sorted(by: >))
    }

    @Test("Из двух вариантов одного размера берётся чёткий (Retina): 1280×800 и 1024×640 у панелей — с пикселями вдвое")
    func sharpPreferred() {
        let choices = ModeChoices.build(catalog: ModeFixture.panelLM, current: ModeFixture.currentLM)
        let byID = Dictionary(uniqueKeysWithValues: choices.map { ($0.id, $0.spec) })
        #expect(byID["1280x800"] == ModeFixture.spec(1280, 800, px: (2560, 1600)))
        #expect(byID["1024x640"] == ModeFixture.spec(1024, 640, px: (2048, 1280)))
        #expect(byID["800x600"] == ModeFixture.spec(800, 600, px: (1600, 1200)))
        #expect(byID["1920x1200"]?.isHiDPI == false, "чёткого 1920×1200 у панели нет — берётся обычный")
        // У правой нечёткий 1280×800 стоит в каталоге раньше чёткого — всё равно берётся чёткий.
        let right = ModeChoices.build(catalog: ModeFixture.panelR, current: ModeFixture.currentR)
        #expect(right.first { $0.id == "1280x800" }?.spec == ModeFixture.spec(1280, 800, px: (2560, 1600)))
        #expect(right.first { $0.id == "1024x768" }?.spec.isHiDPI == true)
    }

    @Test("Размер, который стоит сейчас, представляет сам нынешний режим: нечёткий 1280×800 сейчас не подменяется чётким")
    func currentRepresentsItsSize() {
        let current = ModeFixture.spec(1280, 800)
        let choices = ModeChoices.build(catalog: ModeFixture.panelLM, current: current)
        let chosen = choices.first { $0.id == "1280x800" }
        #expect(chosen?.spec == current && chosen?.isCurrent == true)
        #expect(choices.filter(\.isCurrent).count == 1)
    }

    @Test("Сейчас нечёткий 1280×800, а у размера есть чёткий: чёткий двойник — отдельным вариантом сразу после нынешнего, «по умолчанию» — у него")
    func sharpTwinOfCurrentPlainMode() throws {
        let choices = ModeChoices.build(catalog: ModeFixture.panelLM, current: ModeFixture.spec(1280, 800))
        #expect(choices.count == 18, "17 размеров и чёткий двойник нынешнего")
        let index = try #require(choices.firstIndex { $0.id == "1280x800" })
        let twin = choices[index + 1]
        #expect(twin.id == "1280x800" + ModeChoices.sharpSuffix && twin.spec == ModeFixture.spec(1280, 800, px: (2560, 1600)))
        #expect(!twin.isCurrent && twin.isDefault, "флаг системы «по умолчанию» стоит на чётком 1280×800")
        #expect(choices.filter(\.isDefault).count == 1 && choices.filter(\.isCurrent).count == 1)
        #expect(Set(choices.map(\.id)).count == choices.count, "ключи без повторов")
        // Сейчас чёткий — двойника нет: нечёткий того же размера хуже, отдельно его не предлагаем.
        #expect(ModeChoices.build(catalog: ModeFixture.panelLM, current: ModeFixture.currentLM).count == 17)
    }

    @Test("Ровно один «сейчас»: у панелей — 2048×1280 и 2560×1600, у встроенного — чёткий 2056×1329 при 120 Гц")
    func exactlyOneCurrent() {
        let lm = ModeChoices.build(catalog: ModeFixture.panelLM, current: ModeFixture.currentLM)
        let r = ModeChoices.build(catalog: ModeFixture.panelR, current: ModeFixture.currentR)
        let builtin = ModeChoices.build(catalog: ModeFixture.builtin, current: ModeFixture.currentBuiltin)
        #expect(lm.filter(\.isCurrent).map(\.id) == ["2048x1280"])
        #expect(r.filter(\.isCurrent).map(\.id) == ["2560x1600"])
        #expect(builtin.filter(\.isCurrent).map(\.spec) == [ModeFixture.currentBuiltin])
    }

    @Test("«По умолчанию» — ровно один, по флагу системы: у панелей чёткий 1280×800, у встроенного чёткий 1728×1117")
    func systemDefault() {
        let lm = ModeChoices.build(catalog: ModeFixture.panelLM, current: ModeFixture.currentLM)
        let r = ModeChoices.build(catalog: ModeFixture.panelR, current: ModeFixture.currentR)
        let builtin = ModeChoices.build(catalog: ModeFixture.builtin, current: ModeFixture.currentBuiltin)
        #expect(lm.filter(\.isDefault).map(\.id) == ["1280x800"])
        #expect(r.filter(\.isDefault).map(\.id) == ["1280x800"])
        #expect(builtin.filter(\.isDefault).map(\.id) == ["1728x1117"])
    }

    @Test("Флаг системы «по умолчанию» главнее флага «родной»: стоит на другом размере — берётся он")
    func defaultFlagWinsOverNative() {
        let catalog = [
            CatalogMode(spec: ModeFixture.spec(2560, 1440), isNative: true),
            CatalogMode(spec: ModeFixture.spec(1920, 1080), isDefault: true),
            CatalogMode(spec: ModeFixture.spec(1280, 720, px: (2560, 1440)), isNative: true),
        ]
        #expect(ModeChoices.build(catalog: catalog, current: nil).filter(\.isDefault).map(\.id) == ["1920x1080"])
    }

    @Test("Без флага «по умолчанию» — по флагу «родной», чёткий раньше; без флагов вовсе — самый крупный нечёткий")
    func defaultFallbacks() {
        let withoutDefault = ModeFixture.panelLM.map { CatalogMode(spec: $0.spec, isNative: $0.isNative) }
        #expect(ModeChoices.build(catalog: withoutDefault, current: ModeFixture.currentLM).filter(\.isDefault).map(\.id) == ["1280x800"])
        let bare = ModeFixture.panelLM.map { CatalogMode(spec: $0.spec) }
        #expect(ModeChoices.build(catalog: bare, current: ModeFixture.currentLM).filter(\.isDefault).map(\.id) == ["2560x1600"])
        let onlySharp = [CatalogMode(spec: ModeFixture.spec(1280, 800, px: (2560, 1600))), CatalogMode(spec: ModeFixture.spec(1024, 640, px: (2048, 1280)))]
        #expect(ModeChoices.build(catalog: onlySharp, current: nil).filter(\.isDefault).map(\.id) == ["1280x800"], "нечётких нет — первый (самый крупный)")
    }

    @Test("Частота — нынешняя, если она есть у размера: встроенный на 120 Гц — все варианты 120; на 60 — ровно 60, а не 59,94")
    func refreshFollowsCurrent() {
        let at120 = ModeChoices.build(catalog: ModeFixture.builtin, current: ModeFixture.currentBuiltin)
        #expect(at120.count == 22)
        #expect(at120.allSatisfy { $0.spec.hz == 120 })
        let current60 = ModeFixture.spec(2056, 1329, px: (4112, 2658), hz: 60)
        let at60 = ModeChoices.build(catalog: ModeFixture.builtin, current: current60)
        #expect(at60.allSatisfy { $0.spec.hz == 60 }, "\(Set(at60.map(\.spec.hz)))")
        // 59,94 стоит в каталоге раньше 60 — всё равно берётся точная частота.
        let reordered = ModeFixture.builtin.sorted { $0.spec.hz < $1.spec.hz }
        #expect(ModeChoices.build(catalog: reordered, current: current60).allSatisfy { $0.spec.hz == 60 })
    }

    @Test("Нынешней частоты у размера нет — берётся наибольшая")
    func refreshFallsBackToHighest() {
        let catalog = [
            CatalogMode(spec: ModeFixture.spec(1920, 1080, hz: 30)), CatalogMode(spec: ModeFixture.spec(1920, 1080, hz: 60)),
            CatalogMode(spec: ModeFixture.spec(1920, 1080, hz: 50)), CatalogMode(spec: ModeFixture.spec(3840, 2160, hz: 30)),
        ]
        let choices = ModeChoices.build(catalog: catalog, current: ModeFixture.spec(3840, 2160, hz: 30))
        #expect(choices.first { $0.id == "1920x1080" }?.spec.hz == 30, "нынешние 30 Гц есть и у 1920×1080 — частота не меняется")
        let at144 = ModeChoices.build(catalog: catalog, current: ModeFixture.spec(3840, 2160, hz: 144))
        #expect(at144.first { $0.id == "1920x1080" }?.spec.hz == 60, "144 Гц у размера нет — наибольшая")
    }

    @Test("Нынешнего режима нет в каталоге (не «годный») — он всё равно в списке, отмечен «сейчас»")
    func currentMissingFromCatalogIsAdded() {
        let odd = ModeFixture.spec(1728, 1000)
        let choices = ModeChoices.build(catalog: ModeFixture.panelLM, current: odd)
        #expect(choices.count == 18)
        #expect(choices.filter(\.isCurrent).map(\.spec) == [odd])
    }

    @Test("Ключи устойчивы: одинаковы на двух чтениях и не зависят от порядка каталога и частоты")
    func stableIDs() {
        let first = ModeChoices.build(catalog: ModeFixture.panelR, current: ModeFixture.currentR)
        let second = ModeChoices.build(catalog: ModeFixture.panelR.reversed(), current: ModeFixture.currentR)
        #expect(first == second)
        #expect(first.allSatisfy { $0.id == ModeChoices.id(width: $0.spec.width, height: $0.spec.height) })
        let at120 = ModeChoices.build(catalog: ModeFixture.builtin, current: ModeFixture.currentBuiltin)
        let at60 = ModeChoices.build(catalog: ModeFixture.builtin, current: ModeFixture.spec(2056, 1329, px: (4112, 2658), hz: 60))
        #expect(at120.map(\.id) == at60.map(\.id))
    }

    @Test("Пустой каталог и неизвестный режим: вариантов нет, ничего не падает")
    func empty() {
        #expect(ModeChoices.build(catalog: [], current: nil).isEmpty)
        #expect(ModeChoices.build(catalog: [], current: ModeSpec(width: 0, height: 0, pixelWidth: 0, pixelHeight: 0, hz: 0)).isEmpty)
        #expect(ModeChoices.build(catalog: [], current: ModeFixture.currentLM).map(\.id) == ["2048x1280"])
    }
}

@Suite("План применения: точная частота")
struct PickModeTests {
    @Test("Нужен режим 60 Гц, в каталоге рядом 59,94 (раньше) и 60 — берётся 60, без пометки «замена»")
    func exactRefreshWins() throws {
        let wanted = ModeFixture.spec(1728, 1117, px: (3456, 2234), hz: 60)
        let available = [ModeFixture.spec(1728, 1117, px: (3456, 2234), hz: 59.94), wanted]
        let (picked, substituted) = try #require(ApplyPlanner.pickMode(wanted: wanted, from: available))
        #expect(picked.hz == 60 && !substituted)
    }

    @Test("Частота неизвестна (0) — берётся первый подходящий, как раньше")
    func unknownRefreshTakesFirst() throws {
        let wanted = ModeFixture.spec(1728, 1117, px: (3456, 2234), hz: 0)
        let available = [ModeFixture.spec(1728, 1117, px: (3456, 2234), hz: 120), ModeFixture.spec(1728, 1117, px: (3456, 2234), hz: 60)]
        #expect(try #require(ApplyPlanner.pickMode(wanted: wanted, from: available)).0.hz == 120)
    }

    @Test("Нужного чёткого режима нет (DisplayLink теряет часть чётких) — замена тем же размером другого вида, расстановка не меняется")
    func sameSizeOtherKindSubstitutes() throws {
        let wanted = ModeFixture.spec(1280, 800, px: (2560, 1600))
        let available = [ModeFixture.spec(1440, 900, px: (2880, 1800)), ModeFixture.spec(1280, 800), ModeFixture.spec(1024, 640, px: (2048, 1280))]
        let (picked, substituted) = try #require(ApplyPlanner.pickMode(wanted: wanted, from: available))
        #expect(picked == ModeFixture.spec(1280, 800) && substituted, "тот же размер в точках важнее того же вида: \(picked)")
    }
}

/// Подставная транзакция: смена режима отвечает заданным кодом.
private final class ModeCodeTransaction: DisplayConfigTransaction {
    let code: Int32
    init(code: Int32) { self.code = code }
    func setOrigin(runtimeID: UInt32, x: Int32, y: Int32) -> Int32 { 0 }
    func setMode(runtimeID: UInt32, mode: ModeSpec) -> Int32 { code }
    func setMirror(runtimeID: UInt32, of masterID: UInt32?) -> Int32 { 0 }
    func complete(option: ApplyOption) -> Int32 { 0 }
    func cancel() {}
}

private struct ModeCodeAPI: DisplayConfigAPI {
    let code: Int32
    func begin() -> (any DisplayConfigTransaction)? { ModeCodeTransaction(code: code) }
}

@Suite("Запись режима: «режима нет» — не отказ системы")
struct ModeNotFoundTests {
    private func plan(_ wanted: ModeSpec) -> ApplyPlan {
        ApplyPlan(
            profileID: UUID(), fingerprint: "f",
            modeSteps: [ModeStep(runtimeID: 10, slot: "правая", from: ModeFixture.currentR, to: wanted, substituted: false)],
            originSteps: [], parkedExtras: [], option: .permanently, isComplete: true)
    }

    @Test("У экрана не нашлось режима при записи — «у экрана нет режима», а не «система отказала (код −2)»")
    func modeNotFoundIsModeUnavailable() async {
        let wanted = ModeFixture.spec(1920, 1200)
        let result = await DisplayLayoutApplier(api: ModeCodeAPI(code: DisplayConfigCodes.modeNotFound)).commit(plan(wanted))
        #expect(result == .failure(.modeUnavailable(slot: "правая", wanted: wanted)))
        let refused = await DisplayLayoutApplier(api: ModeCodeAPI(code: 1004)).commit(plan(wanted))
        #expect(refused == .failure(.cg(step: "mode:правая", code: 1004)), "настоящий отказ системы остаётся отказом системы")
    }
}
