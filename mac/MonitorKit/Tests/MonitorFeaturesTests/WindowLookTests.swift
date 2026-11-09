import AppKit
import Foundation
import MonitorCore
import MonitorDesign
import Testing
@testable import MonitorFeatures

// ═══════════════════════════════════════════════════════════════════════════════
// Вид окна без экрана: что стоит в шапке, «Стекло окна» в файле настроек, логотип и словарь значков.
// ═══════════════════════════════════════════════════════════════════════════════

@Suite("Шапка окна: что в ней стоит")
struct WindowToolbarSpecTests {
    @Test("Права выданы: тихий значок; справа «Профили · Настройки»; «Перезапустить» нет")
    func calmDay() {
        let spec = WindowToolbarSpec.make(permission: .granted, installedUpdate: nil, selectedPane: .now)
        #expect(spec.access == .granted)
        #expect(spec.panes == [.profiles, .settings], "журнала в окне нет")
        #expect(spec.relaunch == nil)
        #expect(spec.selected == nil)
    }

    @Test("Доступ не выдан или выдан прежней сборке — заметная кнопка «Нужен доступ»; не проверено — тихий значок")
    func accessStates() {
        #expect(WindowToolbarSpec.make(permission: .notGranted, installedUpdate: nil, selectedPane: .now).access == .needsAttention)
        #expect(WindowToolbarSpec.make(permission: .grantedToEarlierBuild, installedUpdate: nil, selectedPane: .now).access == .needsAttention)
        #expect(WindowToolbarSpec.make(permission: .unknown, installedUpdate: nil, selectedPane: .now).access == .unknown)
    }

    @Test("«Перезапустить» — только когда поверх открытой программы поставили новую сборку; открытая панель отмечена")
    func relaunchAndSelection() {
        let spec = WindowToolbarSpec.make(permission: .granted, installedUpdate: InstalledUpdate(version: "0.1.0 (75)"), selectedPane: .settings)
        #expect(spec.relaunch == "Перезапустить")
        #expect(spec.selected == .settings)
    }

    @MainActor
    @Test("Капсулы своих расстановок: по порядку создания, выбранная отмечена, нажатие — «включить» её; в конце «+»")
    func currentArrangements() throws {
        let strip = try #require(AppModel.showcase { _ in }.toolbarSpec.arrangements)
        #expect(strip.source == .current && strip.offersNew && strip.enabled && strip.hint == nil)
        #expect(strip.chips.map(\.name) == ["Работа", "Монтаж"] && strip.chips.map(\.isActive) == [true, false])
        #expect(strip.chips.map(\.command) == [.applyArrangement("arr-work"), .applyArrangement("arr-edit")])
        #expect(strip.chips.first?.summary == "9 окон на 4 столах")
    }

    @MainActor
    @Test("Новые мониторы, у прежних есть профили: капсул нет (прежние — не капсулами); их предлагают один раз — «Взять» / «Не нужно»")
    func predecessorArrangements() throws {
        let model = AppModel.showcase {
            $0.display = MonitorFixtures.replacedSetDisplay
            $0.windows = MonitorFixtures.replacedSetWindowState
            $0.canvas = MonitorFixtures.replacedSet
            $0.windowProfiles = MonitorFixtures.replacedSetWindowProfiles()
            $0.profiles = ProfileRow.merge(display: MonitorFixtures.replacedSetProfiles(), windows: MonitorFixtures.replacedSetWindowProfiles())
        }
        #expect(model.toolbarSpec.arrangements == nil)
        let source = try #require(model.carryOverSource)
        #expect(source.setID == MonitorFixtures.oldSetID && source.arrangements.map(\.name) == ["Первая", "Вторая"])
        let decided = AppModel.showcase {
            $0.display = MonitorFixtures.replacedSetDisplay
            $0.windows = MonitorFixtures.replacedSetWindowState
            $0.canvas = MonitorFixtures.replacedSet
            $0.windowProfiles = MonitorFixtures.replacedSetWindowProfiles()
            $0.settings.carryOverHandled = [MonitorFixtures.oldSetID]
        }
        #expect(decided.carryOverSource == nil, "решено — не предлагаем")
    }

    @MainActor
    @Test("Расстановок нет ни у этих мониторов, ни у прежних — капсул нет (в шапке тогда «+ Новая расстановка»)")
    func noArrangements() {
        var infos = MonitorFixtures.windowProfiles()
        infos[0].arrangements = []
        let model = AppModel.showcase {
            $0.windowProfiles = infos
            $0.profiles = ProfileRow.merge(display: MonitorFixtures.profiles(), windows: infos)
        }
        #expect(model.toolbarSpec.arrangements == nil)
        let fit = ArrangementStripFit.layout(strip: nil, windowWidth: 1120, pageWidth: 1120, spec: model.toolbarSpec)
        #expect(fit.showsNew && fit.newIsLabelled && fit.visible.isEmpty)
    }
}

@Suite("«Стекло окна»: настройка и правило плотности", .timeLimit(.minutes(1)))
struct WindowGlassTests {
    @Test("Файл настроек прежней версии без «Стекла окна» читается: стекло по умолчанию (0,55, как в DeskOS); версия схемы та же")
    func oldFileReads() throws {
        let old = try JSONDecoder().decode(AppSettingsValues.self, from: Data(#"{"schemaVersion": 1, "autoRestore": true}"#.utf8))
        #expect(old.autoRestore)
        #expect(old.windowGlass == WindowGlassDefaults.standard)
        #expect(AppSettingsValues.schemaVersion == 1, "новое поле не поднимает версию: прежние сборки читают файл")
    }

    @Test("Значение из файла приводится к пределам 0…1; запись и чтение сохраняют его")
    func clampedAndRoundTrips() throws {
        let wild = try JSONDecoder().decode(AppSettingsValues.self, from: Data(#"{"schemaVersion": 1, "windowGlass": 7}"#.utf8))
        #expect(wild.windowGlass == 1)
        let negative = try JSONDecoder().decode(AppSettingsValues.self, from: Data(#"{"schemaVersion": 1, "windowGlass": -2}"#.utf8))
        #expect(negative.windowGlass == 0)
        var values = AppSettingsValues()
        values.windowGlass = 0.3
        let back = try JSONDecoder().decode(AppSettingsValues.self, from: JSONEncoder().encode(values))
        #expect(back.windowGlass == 0.3)
    }

    @Test("Шаг 5 % без хвоста двоичной дроби: в файле настроек «0.15», а не «0.15000000000000002»; не число — по умолчанию")
    func stepWithoutBinaryTail() throws {
        for (raw, expected) in [(0.149, 0.15), (0.3, 0.3), (0.71, 0.7), (0.35, 0.35), (0.999, 1.0)] {
            #expect(Quantize.toStep(raw, 0.05) == expected, "\(raw): ровно \(expected), без хвоста")
            let json = try #require(String(data: JSONEncoder().encode(AppSettingsValues(windowGlass: Quantize.toStep(raw, 0.05))), encoding: .utf8))
            #expect(json.range(of: #"\d{6,}"#, options: .regularExpression) == nil, "в файле нет хвоста двоичной дроби: \(json)")
        }
        #expect((0.15 / 0.05).rounded() * 0.05 != 0.15, "прежняя формула давала 0.15000000000000002 — потому и поправлено")
        #expect(Quantize.toStep(73, 5) == 75, "шаг яркости — целые проценты")
        #expect(WindowGlassRule.clamped(.nan) == WindowGlassRule.standard)
        #expect(WindowGlassRule.overlayOpacity(amount: .nan, reduceTransparency: false).isFinite)
    }

    @Test("Плотность подложки: 0 — почти сплошная, 1 — прозрачная, «Уменьшить прозрачность» — сплошная")
    func overlayRule() {
        #expect(abs(WindowGlassRule.overlayOpacity(amount: 0, reduceTransparency: false) - 0.92) < 0.0001)
        #expect(WindowGlassRule.overlayOpacity(amount: 1, reduceTransparency: false) == 0)
        #expect(abs(WindowGlassRule.overlayOpacity(amount: 0.55, reduceTransparency: false) - 0.414) < 0.0001)
        #expect(WindowGlassRule.overlayOpacity(amount: 1, reduceTransparency: true) == 1)
        #expect(WindowGlassRule.overlayOpacity(amount: 9, reduceTransparency: false) == 0, "за пределами — как на краю")
    }

    @MainActor
    @Test("Модель: пока тянут ползунок, файл не пишется; отпустили — записан один раз; шаг 5 %; окно закрыли — недописанное пишется")
    func modelPersists() async {
        let rig = ModelRig()
        await rig.start()
        rig.model.setWindowGlass(0.71, persist: false)
        #expect(abs(rig.model.settings.windowGlass - 0.7) < 0.0001, "шаг 5 %")
        #expect(rig.store.load().windowGlass == WindowGlassDefaults.standard, "пока тянут — файл прежний")
        rig.model.persistWindowGlass()
        #expect(abs(rig.store.load().windowGlass - 0.7) < 0.0001)

        rig.model.setWindowGlass(0.2, persist: false)
        rig.model.windowDisappeared()
        #expect(abs(rig.store.load().windowGlass - 0.2) < 0.0001, "окно закрыли посреди движения — значение не потерялось")
        rig.model.stop()
    }
}

@Suite("Логотип и значки")
struct BrandAndIconsTests {
    @Test("Логотип «pano» собран из файла владельца целиком: поле 2790×861, четыре буквы и три «дырки»")
    func logoGeometry() {
        let box = PanoLogoGeometry.word.boundingBoxOfPath
        #expect(abs(box.minX) < 0.5 && abs(box.minY) < 0.5, "\(box)")
        #expect(abs(box.width - 2789.02) < 1 && abs(box.height - 861) < 0.5, "слово во всё поле файла: \(box)")
        var subpaths = 0
        PanoLogoGeometry.word.applyWithBlock { element in
            if element.pointee.type == .moveToPoint { subpaths += 1 }
        }
        #expect(subpaths == 7, "p, a, n, o и «дырки» p, a, o")
        let mark = PanoLogoGeometry.mark.boundingBoxOfPath
        #expect(abs(mark.width - 635) < 1 && abs(mark.height - 861) < 0.5, "знак «p» с выносным элементом: \(mark)")
    }

    @Test("Один знак — одно значение: значки словаря не повторяются (кроме «окна», которым же открывается окно)")
    func iconsAreDistinct() {
        let meaningful = PanoIcon.all.filter { $0 != PanoIcon.window }
        #expect(Set(meaningful).count == meaningful.count, "повторы: \(meaningful)")
        #expect(PanoIcon.restore != PanoIcon.undo, "«Вернуть» и «Отменить» — разные стрелки")
        #expect(Pane.profiles.symbol != "display.2", "«Профили» не путаются со значком строки меню")
        #expect(PanoIcon.monitorSet != PanoIcon.profiles, "у наборов мониторов свой знак, не как у расстановок окон")
        for symbol in PanoIcon.all {
            #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "нет в SF Symbols: \(symbol)")
        }
    }
}
