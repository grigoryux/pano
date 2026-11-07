import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorDisplays

@Suite("Отпечаток набора экранов")
struct FingerprintTests {
    @Test("Не зависит ни от порядка экранов, ни от их номеров в системе")
    func independentOfOrderAndRuntimeIDs() {
        let a = Fixture.good(rightID: 10).displays
        let b = [Fixture.right(id: 22), Fixture.middle(id: 7), Fixture.builtin(id: 3), Fixture.left(id: 9)]
        #expect(DisplaySetFingerprint.make(for: a) == DisplaySetFingerprint.make(for: b))
    }

    @Test("Не зависит от положений и режимов: это «кто на месте», а не «как стоят»")
    func independentOfGeometry() {
        let moved = [
            Fixture.builtin(), Fixture.left(origin: CGPoint(x: 8, y: -1280), mode: Fixture.panelMode(1920, 1200)),
            Fixture.middle(origin: CGPoint(x: -2040, y: -1280)), Fixture.right(),
        ]
        #expect(DisplaySetFingerprint.make(for: moved) == DisplaySetFingerprint.make(for: Fixture.good().displays))
    }

    @Test("Закрытая крышка — другой набор: встроенный экран неактивен")
    func lidClosedIsAnotherSet() {
        let open = Fixture.good().displays
        let closed = [Fixture.builtin(active: false), Fixture.left(), Fixture.middle(), Fixture.right()]
        #expect(DisplaySetFingerprint.make(for: open) != DisplaySetFingerprint.make(for: closed))
        #expect(DisplaySetFingerprint.tokens(for: closed).count == 3)
    }

    @Test("Нет одного экрана — другой отпечаток")
    func missingDisplayChangesFingerprint() {
        let full = DisplaySetFingerprint.make(for: Fixture.good().displays)
        let withoutRight = DisplaySetFingerprint.make(for: [Fixture.builtin(), Fixture.left(), Fixture.middle()])
        #expect(full != withoutRight)
    }

    @Test("У близнецов токены различаются номером; результат — 64 шестнадцатеричных знака и стабилен")
    func twinsGetOrdinalsAndHashIsStable() {
        let twins = [Fixture.twin(id: 5, unit: 1, origin: .zero), Fixture.twin(id: 6, unit: 2, origin: .zero)]
        let tokens = DisplaySetFingerprint.tokens(for: twins)
        #expect(tokens.count == 2 && tokens[0] != tokens[1])
        #expect(tokens[0].hasSuffix("#0") && tokens[1].hasSuffix("#1"))
        let hash = DisplaySetFingerprint.make(for: twins)
        #expect(hash.count == 64 && hash.allSatisfy { $0.isHexDigit })
        #expect(hash == DisplaySetFingerprint.make(for: twins.reversed()))
        #expect(DisplaySetFingerprint.short(hash).count == 12)
    }
}

@Suite("Подбор профиля по составу экранов")
struct MatcherTests {
    private func document(_ profiles: DisplayProfile...) -> LayoutDocument {
        LayoutDocument(assignments: Fixture.slots, profiles: profiles)
    }

    @Test("Полный набор подходит; лишний экран (телевизор) не мешает и не создаёт профиля")
    func completeWithExtras() {
        let profile = Fixture.profile()
        let snapshot = DisplaySnapshot(
            capturedAt: Date(), displays: Fixture.good().displays + [Fixture.television()], mainID: 1)
        let doc = document(profile)
        #expect(ProfileMatcher.match(snapshot: snapshot, document: doc) == .complete(profile))
        #expect(ProfileMatcher.extras(snapshot: snapshot, profile: profile).map(\.runtimeID) == [30])
        #expect(doc.profiles.count == 1)
    }

    @Test("Пока правая панель не пришла — частичный набор; видно, чего не хватает")
    func partialWhileAssembling() throws {
        let profile = Fixture.profile()
        let assembling = DisplaySnapshot(
            capturedAt: Date(), displays: [Fixture.builtin(), Fixture.left(), Fixture.middle()], mainID: 1)
        guard case .partial(let partial) = ProfileMatcher.match(snapshot: assembling, document: document(profile)) else {
            Issue.record("ожидался .partial")
            return
        }
        #expect(partial.profile == profile)
        #expect(partial.missing.map(\.name) == ["TriFold-R"])
    }

    @Test("Крышка закрыта: встроенный экран виден системе, но выключен — профиль с ним не «неполный набор», ждать нечего")
    func switchedOffDisplayIsNotAwaited() {
        let profile = Fixture.profile()
        let lidClosed = DisplaySnapshot(
            capturedAt: Date(), displays: [Fixture.builtin(active: false), Fixture.left(), Fixture.middle(), Fixture.right()], mainID: 4)
        #expect(ProfileMatcher.match(snapshot: lidClosed, document: document(profile)) == .unknown,
                "экран из профиля не придёт: он выключен, а не опаздывает")
        // Раскладка для набора с закрытой крышкой сохранена: она подходит сразу, большой профиль не ждём.
        let closedProfile = Fixture.profile(from: lidClosed, name: "Крышка закрыта")
        let candidates = ProfileMatcher.candidates(snapshot: lidClosed, document: document(profile, closedProfile))
        #expect(candidates.complete == closedProfile)
        #expect(candidates.partial == nil, "ждать выключенный встроенный экран нечего")
    }

    @Test("Экрана нет вовсе (не онлайн) — по-прежнему «неполный набор»: он может прийти позже")
    func absentDisplayIsStillAwaited() {
        let absent = DisplaySnapshot(capturedAt: Date(), displays: [Fixture.builtin(), Fixture.left(), Fixture.middle()], mainID: 1)
        guard case .partial = ProfileMatcher.match(snapshot: absent, document: document(Fixture.profile())) else {
            Issue.record("ожидался .partial")
            return
        }
    }

    @Test("Побеждает самый большой из подходящих профилей")
    func largestSatisfiedWins() {
        let small = Fixture.profile(
            from: DisplaySnapshot(capturedAt: Date(), displays: [Fixture.builtin(), Fixture.left(), Fixture.middle()], mainID: 1),
            name: "Ноутбук и две панели")
        let big = Fixture.profile(name: "Все четыре")
        let doc = document(small, big)
        #expect(ProfileMatcher.match(snapshot: Fixture.good(), document: doc) == .complete(big))
    }

    @Test("Подходит меньший профиль, но большой ещё ждёт правую панель: видны оба кандидата")
    func smallerCompleteBiggerPartial() {
        let small = Fixture.profile(
            from: DisplaySnapshot(capturedAt: Date(), displays: [Fixture.builtin(), Fixture.left(), Fixture.middle()], mainID: 1),
            name: "Ноутбук и две панели")
        let big = Fixture.profile(name: "Все четыре")
        let assembling = DisplaySnapshot(capturedAt: Date(), displays: [Fixture.builtin(), Fixture.left(), Fixture.middle()], mainID: 1)
        let candidates = ProfileMatcher.candidates(snapshot: assembling, document: document(small, big))
        #expect(candidates.complete == small)
        #expect(candidates.partial?.profile == big)
        #expect(candidates.partial?.missing.map(\.name) == ["TriFold-R"])
        // Большого уже нет среди кандидатов, если меньший — самый большой из возможных.
        let none = ProfileMatcher.candidates(snapshot: Fixture.good(), document: document(small))
        #expect(none.complete == small && none.partial == nil)
    }

    @Test("Ничего общего с профилями — «неизвестный набор»")
    func unknownSet() {
        let other = DisplaySnapshot(capturedAt: Date(), displays: [Fixture.television()], mainID: 30)
        #expect(ProfileMatcher.match(snapshot: other, document: document(Fixture.profile())) == .unknown)
        #expect(ProfileMatcher.match(snapshot: Fixture.good(), document: LayoutDocument()) == .unknown)
    }

    @Test("Привязка по токену находит живые экраны профиля даже при новых номерах")
    func bindFindsDisplaysByToken() {
        let profile = Fixture.profile()
        let snapshot = Fixture.good(rightID: 22)
        let bindings = ProfileMatcher.bind(snapshot: snapshot, profile: profile)
        #expect(bindings.count == 4)
        #expect(bindings.allSatisfy { $0.display != nil })
        #expect(bindings.first { $0.layout.slot == "правая" }?.display?.runtimeID == 22)
    }
}

@Suite("Разница между живыми экранами и профилем")
struct DiffTests {
    @Test("Совпадает с профилем — разницы нет")
    func emptyWhenEqual() {
        let diff = DisplayDiff.compare(snapshot: Fixture.good(), profile: Fixture.profile())
        #expect(diff.isEmpty)
        #expect(diff.entries.isEmpty && diff.missing.isEmpty && diff.extras.isEmpty)
    }

    @Test("Случай 15:13: левая встала на x=8, средняя на x=−2040 — разница показывает обе панели")
    func swappedLeftAndMiddleAreDetected() throws {
        let profile = Fixture.profile()
        let swapped = DisplaySnapshot(
            capturedAt: Date(),
            displays: [
                Fixture.builtin(), Fixture.left(origin: CGPoint(x: 8, y: -1280)),
                Fixture.middle(origin: CGPoint(x: -2040, y: -1280)), Fixture.right(),
            ],
            mainID: 1)
        let diff = DisplayDiff.compare(snapshot: swapped, profile: profile)
        #expect(!diff.isEmpty)
        let left = try #require(diff.entries.first { $0.slot == "левая" })
        let middle = try #require(diff.entries.first { $0.slot == "средняя" })
        #expect(left.originDelta == CGVector(dx: -2056, dy: 0))
        #expect(middle.originDelta == CGVector(dx: 2040, dy: 0))
        #expect(diff.entries.count == 2, "ноутбук и правая стоят как надо")
    }

    @Test("Другое разрешение показывается как смена режима")
    func modeChangeIsReported() throws {
        let profile = Fixture.profile()
        let snapshot = DisplaySnapshot(
            capturedAt: Date(),
            displays: [Fixture.builtin(), Fixture.left(mode: Fixture.panelMode(1920, 1200)), Fixture.middle(), Fixture.right()],
            mainID: 1)
        let diff = DisplayDiff.compare(snapshot: snapshot, profile: profile)
        let entry = try #require(diff.entries.first { $0.slot == "левая" })
        #expect(entry.originDelta == nil)
        #expect(entry.modeChange?.from.width == 1920 && entry.modeChange?.to.width == 2048)
    }

    @Test("Нет экрана на месте — он в списке отсутствующих; лишний экран разницы не создаёт")
    func missingAndExtra() {
        let profile = Fixture.profile()
        let snapshot = DisplaySnapshot(
            capturedAt: Date(), displays: [Fixture.builtin(), Fixture.left(), Fixture.middle(), Fixture.television()], mainID: 1)
        let diff = DisplayDiff.compare(snapshot: snapshot, profile: profile)
        #expect(diff.missing == ["правая"])
        #expect(diff.extras == [30])
        #expect(!diff.isEmpty)
        let onlyExtra = DisplayDiff.compare(
            snapshot: DisplaySnapshot(capturedAt: Date(), displays: Fixture.good().displays + [Fixture.television()], mainID: 1),
            profile: profile)
        #expect(onlyExtra.isEmpty && onlyExtra.extras == [30])
    }

    @Test("Главный экран по профилю и по факту не совпадает — отмечается")
    func mainDisplayChange() throws {
        let profile = Fixture.profile()
        let snapshot = DisplaySnapshot(capturedAt: Date(), displays: Fixture.good().displays, mainID: 4)
        let diff = DisplayDiff.compare(snapshot: snapshot, profile: profile)
        #expect(diff.entries.contains { $0.slot == "ноутбук" && $0.mainChange })
        #expect(diff.entries.contains { $0.slot == "средняя" && $0.mainChange })
    }

    @Test("Режим сравнивается с допуском по частоте; нулевая частота (виртуальный экран) не считается отличием")
    func modeToleranceAndUnknownHz() {
        let a = ModeSpec(width: 2560, height: 1600, pixelWidth: 2560, pixelHeight: 1600, hz: 60)
        #expect(a.isClose(to: ModeSpec(width: 2560, height: 1600, pixelWidth: 2560, pixelHeight: 1600, hz: 59.7)))
        #expect(!a.isClose(to: ModeSpec(width: 2560, height: 1600, pixelWidth: 2560, pixelHeight: 1600, hz: 50)))
        #expect(a.isClose(to: ModeSpec(width: 2560, height: 1600, pixelWidth: 2560, pixelHeight: 1600, hz: 0)))
        #expect(!a.isClose(to: ModeSpec(width: 1920, height: 1200, pixelWidth: 1920, pixelHeight: 1200, hz: 60)))
        #expect(Fixture.builtin().mode.isHiDPI && !a.isHiDPI)
    }
}

@Suite("Новый набор и видеоповтор")
struct NewSetTests {
    /// Раскладка владельца до 07.11.2026: ноутбук и прежние панели.
    private let oldProfile: DisplayProfile
    /// Документ владельца до 07.11.2026: реестр «ноутбук / левая / средняя / правая» и одна раскладка.
    private let old: LayoutDocument

    init() {
        oldProfile = Fixture.profile()
        old = LayoutDocument(assignments: Fixture.slots, profiles: [oldProfile])
    }

    private func snapshot(_ displays: [ObservedDisplay], main: UInt32? = 1) -> DisplaySnapshot {
        DisplaySnapshot(capturedAt: Date(timeIntervalSince1970: 1_760_000_000), displays: displays, mainID: main)
    }

    @Test("Видеоповтор не входит в набор: отпечаток, токены, рабочий стол и «лишние» — без него; подпись состояния его замечает")
    func mirrorIsNotPartOfTheSet() {
        let four = [Fixture.builtin(), Fixture.newMiddle(), Fixture.newLeft(), Fixture.newRight()]
        let hidden = Fixture.newTripleSnapshot(phantomMirrorOf: Fixture.newMiddle().runtimeID)
        #expect(DisplaySetFingerprint.make(for: hidden.displays) == DisplaySetFingerprint.make(for: four))
        #expect(DisplaySetFingerprint.tokens(for: hidden.displays).count == 4)
        #expect(hidden.active.map(\.runtimeID).sorted() == [1, 2, 3, 6], "на рабочем столе — без повтора")
        #expect(hidden.mirrored.map(\.runtimeID) == [5])
        #expect(Fixture.phantom(mirrorOf: 2).isActive && !Fixture.phantom(mirrorOf: 2).isOnDesktop, "программный повтор включён, но не на столе")

        // Тот же экран там же, но уже не повтор: подпись другая (это другой набор), отпечаток — тоже.
        var visibleThere = Fixture.phantom(mirrorOf: 2)
        visibleThere.mirrorOf = nil
        let visible = snapshot([Fixture.builtin(), Fixture.newMiddle(), Fixture.newLeft(), visibleThere, Fixture.newRight()])
        #expect(visible.signature != hidden.signature)
        #expect(DisplaySetFingerprint.make(for: visible.displays) != DisplaySetFingerprint.make(for: hidden.displays))

        // Раскладка четырёх подходит полностью; повтор не «лишний» (его не трогают и не отодвигают).
        let profile = Fixture.profile(from: snapshot(four), name: "Новый", assignments: Fixture.sharedSlots)
        let document = LayoutDocument(assignments: Fixture.sharedSlots, profiles: [profile])
        #expect(ProfileMatcher.match(snapshot: hidden, document: document) == .complete(profile))
        #expect(ProfileMatcher.extras(snapshot: hidden, profile: profile).isEmpty)
    }

    @Test("Новый тройной монитор владельца при старой раскладке — новый набор: ни полного, ни «ждём ещё 3»")
    func newTripleIsANewSet() {
        let now = Fixture.newTripleSnapshot()
        let candidates = ProfileMatcher.candidates(snapshot: now, document: old)
        #expect(candidates.complete == nil && candidates.partial == nil, "общий только ноутбук — это не опоздавшие панели")
        #expect(ProfileMatcher.match(snapshot: now, document: old) == .unknown)
        #expect(ProfileMatcher.rejection(profile: oldProfile, snapshot: now) == .replaced, "у чужих имена недостающих панелей")
    }

    @Test("Заменили одну панель (та же «TriFold-R», другой производитель) — новый набор, а не ожидание прежней")
    func replacedSinglePanelIsANewSet() {
        let replaced = snapshot([Fixture.builtin(), Fixture.left(), Fixture.middle(), Fixture.newRight()])
        #expect(ProfileMatcher.match(snapshot: replaced, document: old) == .unknown)
        #expect(ProfileMatcher.rejection(profile: oldProfile, snapshot: replaced) == .replaced)
    }

    @Test("Ноутбук принесли к другому столу (чужие мониторы с другими именами) — новый набор")
    func otherDeskIsANewSet() {
        let office = snapshot([Fixture.builtin(), Fixture.twin(id: 5, unit: 1, origin: CGPoint(x: 0, y: -1440)), Fixture.television()])
        #expect(ProfileMatcher.match(snapshot: office, document: old) == .unknown)
        #expect(ProfileMatcher.rejection(profile: oldProfile, snapshot: office) == .otherDesk)
    }

    @Test("Запомненный «только ноутбук» не проглатывает новый набор как «ноутбук и лишние»; один ноутбук ему подходит")
    func laptopOnlyProfileDoesNotSwallowNewSet() {
        let laptopOnly = Fixture.profile(from: snapshot([Fixture.builtin()]), name: "Только ноутбук")
        let document = LayoutDocument(assignments: Fixture.slots, profiles: [oldProfile, laptopOnly])
        #expect(ProfileMatcher.match(snapshot: Fixture.newTripleSnapshot(), document: document) == .unknown)
        #expect(ProfileMatcher.rejection(profile: laptopOnly, snapshot: Fixture.newTripleSnapshot()) == .otherDesk)
        let alone = ProfileMatcher.candidates(snapshot: snapshot([Fixture.builtin()]), document: document)
        #expect(alone.complete == laptopOnly)
        #expect(alone.partial?.profile == oldProfile, "большой набор по-прежнему ждут: чужих нет")
    }

    @Test("Правая опаздывает, а рядом телевизор — по-прежнему ожидание правой")
    func lateRightWithTelevisionStaysPartial() {
        let late = snapshot([Fixture.builtin(), Fixture.left(), Fixture.middle(), Fixture.television()])
        guard case .partial(let partial) = ProfileMatcher.match(snapshot: late, document: old) else {
            Issue.record("ожидался .partial")
            return
        }
        #expect(partial.missing.map(\.name) == ["TriFold-R"])
        #expect(ProfileMatcher.rejection(profile: oldProfile, snapshot: late) == nil)
        // Полный набор с телевизором — по-прежнему полный.
        let withTV = snapshot(Fixture.good().displays + [Fixture.television()])
        #expect(ProfileMatcher.match(snapshot: withTV, document: old) == .complete(oldProfile))
    }

    @Test("Средняя пришла без имени (запасной паспорт) — безымянный чужим не считается: ожидание, как раньше («не узнан» в окне)")
    func namelessStrangerStaysPartial() {
        let nameless = snapshot([Fixture.builtin(), Fixture.left(), Fixture.unnamed(), Fixture.right()])
        guard case .partial(let partial) = ProfileMatcher.match(snapshot: nameless, document: old) else {
            Issue.record("ожидался .partial")
            return
        }
        #expect(partial.missing.map(\.name) == ["TriFold-M"])
        // С безымянным и одним ноутбуком тоже ждём: правило «другой стол» включают только мониторы с именем.
        let laptopAndNameless = snapshot([Fixture.builtin(), Fixture.unnamed()])
        guard case .partial = ProfileMatcher.match(snapshot: laptopAndNameless, document: old) else {
            Issue.record("ожидался .partial")
            return
        }
    }

    @Test("Один ноутбук без чужих — панели просто опаздывают: ожидание")
    func laptopAloneStaysPartial() {
        let alone = snapshot([Fixture.builtin()])
        guard case .partial(let partial) = ProfileMatcher.match(snapshot: alone, document: old) else {
            Issue.record("ожидался .partial")
            return
        }
        #expect(partial.missing.count == 3)
        #expect(ProfileMatcher.rejection(profile: oldProfile, snapshot: alone) == nil)
    }

    @Test("Монитор набора стал видеоповтором — он не опаздывает, ждать нечего (как закрытая крышка); безымянный повтор узнаётся по паспорту")
    func mirroredMemberIsSwitchedOff() {
        let laptopAndTwo = Fixture.profile(
            from: snapshot([Fixture.builtin(), Fixture.left(), Fixture.middle()]), name: "Ноутбук и две панели")
        for named in [true, false] {
            let mirrored = snapshot([Fixture.builtin(), Fixture.left(), Fixture.middle(), Fixture.right().mirroring(Fixture.middle(), named: named)])
            #expect(ProfileMatcher.match(snapshot: mirrored, document: old) == .unknown, "правая — повтор (имя: \(named)): не ждём")
            let candidates = ProfileMatcher.candidates(
                snapshot: mirrored, document: LayoutDocument(assignments: Fixture.slots, profiles: [oldProfile, laptopAndTwo]))
            #expect(candidates.complete == laptopAndTwo)
            #expect(candidates.partial == nil, "большой набор с повтором вместо правой не ждут (имя: \(named))")
        }
        // Безымянный повтор закрывает одну панель профиля, а не всех с тем же паспортом: левая и средняя — один паспорт, и пропавшую левую
        // по-прежнему ждут, когда средняя — безымянный повтор.
        let middleMirrored = snapshot([Fixture.builtin(), Fixture.middle().mirroring(Fixture.builtin(), named: false), Fixture.right()])
        guard case .partial(let partial) = ProfileMatcher.match(snapshot: middleMirrored, document: old) else {
            Issue.record("ожидался .partial: левой нет, она может прийти")
            return
        }
        #expect(partial.missing.count == 2)
    }
}
