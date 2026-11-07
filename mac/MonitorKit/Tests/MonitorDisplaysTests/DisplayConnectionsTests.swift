import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorDisplays

// Как экран подключён: напрямую или через драйвер (DisplayLink). Ошибочная пометка «через драйвер» хуже никакой: всё, что не сходится,
// — «неизвестно».

@Suite("Подключение экранов: напрямую или через драйвер")
struct DisplayConnectionsTests {
    /// Видеовыходы Mac владельца (замер 21.10.2026): левая и средняя — напрямую, у обеих паспорт «производитель, модель, серийный 3».
    let ownerOutputs = [
        NativeOutput(vendor: 0x9E5, model: 0x1D34, serial: 3),
        NativeOutput(vendor: 0x9E5, model: 0x1D34, serial: 3),
    ]

    @Test("Набор владельца: встроенный, левая и средняя — напрямую, правая (DisplayLink, своего видеовыхода нет) — через драйвер")
    func ownerSet() {
        let displays = [Fixture.builtin(), Fixture.left(), Fixture.middle(), Fixture.right()]
        let kinds = DisplayConnections.classify(displays, outputs: ownerOutputs)
        #expect(kinds[1] == .direct && kinds[2] == .direct && kinds[4] == .direct)
        #expect(kinds[10] == .driver)
    }

    @Test("Видеовыходы не прочитаны — о внешних ничего не утверждаем; встроенный — напрямую всегда")
    func noOutputs() {
        let kinds = DisplayConnections.classify([Fixture.builtin(), Fixture.left(), Fixture.right()], outputs: nil)
        #expect(kinds[1] == .direct)
        #expect(kinds[2] == .unknown && kinds[10] == .unknown)
    }

    @Test("Паспорт на выходе записан иначе (у мониторов Apple так бывает), а лишних экранов нет — «неизвестно», а не «через драйвер»")
    func mismatchWithoutExtraDisplay() {
        let outputs = [NativeOutput(vendor: 0x9E5, model: 0x1D34, serial: 3), NativeOutput(vendor: 0x610, model: 999_999, serial: nil)]
        let kinds = DisplayConnections.classify([Fixture.left(), Fixture.right()], outputs: outputs)
        #expect(kinds[2] == .direct)
        #expect(kinds[10] == .unknown, "внешних экранов столько же, сколько выходов: через драйвер нет никого")
    }

    @Test("Несовпавших больше, чем экранов без своего выхода, — кто из них через драйвер, не понять: «неизвестно» у всех несовпавших")
    func ambiguous() {
        let outputs = [NativeOutput(vendor: 0x610, model: 1, serial: nil)]
        let kinds = DisplayConnections.classify([Fixture.left(), Fixture.right()], outputs: outputs)
        #expect(kinds[2] == .unknown && kinds[10] == .unknown)
    }

    @Test("Близнецы с одним паспортом делят один выход — кто из двоих через драйвер, не понять: «неизвестно» у обоих")
    func twinsShareOneOutput() {
        let kinds = DisplayConnections.classify(
            [Fixture.left(), Fixture.middle(), Fixture.right()],
            outputs: [NativeOutput(vendor: 0x9E5, model: 0x1D34, serial: 3), NativeOutput(vendor: 0x9E5, model: 0x1D34, serial: 156)])
        #expect(kinds[2] == .unknown && kinds[4] == .unknown, "наугад «через драйвер» одному из близнецов — нельзя")
        #expect(kinds[10] == .direct)
    }

    @Test("Видеоповтор оценивается вместе со всеми: выход Mac повторяющего монитора не «лишний», DisplayLink по-прежнему «через драйвер»")
    func mirroredDirectDoesNotPoisonClassification() {
        // Средняя (напрямую) — аппаратный повтор левой: система её не рисует, а выход Mac у неё свой.
        var mirroredMiddle = Fixture.newMiddle().mirroring(Fixture.newLeft())
        mirroredMiddle.isActive = false
        let kinds = DisplayConnections.classify(
            [Fixture.builtin(), Fixture.newLeft(), mirroredMiddle, Fixture.phantom(), Fixture.newRight()], outputs: Fixture.newTripleOutputs)
        #expect(kinds[3] == .direct && kinds[2] == .direct)
        #expect(kinds[5] == .driver && kinds[6] == .driver, "без повтора выход средней остался бы лишним, и всё стало бы «неизвестно»")
    }

    @Test("Выключенный встроенный (закрытая крышка) в счёт не идёт; у выхода без серийного номера — ноль, как у CoreGraphics")
    func inactiveAndNoSerial() {
        let noSerial = ObservedDisplay(
            runtimeID: 30, evidence: DisplayEvidence(name: "Dell", vendor: 0x10AC, model: 0xA0E7, serial: 0, unit: 7, isBuiltin: false),
            isActive: true, bounds: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            mode: ModeSpec(width: 1920, height: 1080, pixelWidth: 1920, pixelHeight: 1080, hz: 60))
        let kinds = DisplayConnections.classify(
            [Fixture.builtin(active: false), noSerial], outputs: [NativeOutput(vendor: 0x10AC, model: 0xA0E7, serial: nil)])
        #expect(kinds[1] == nil, "выключенный экран не оценивается")
        #expect(kinds[30] == .direct)
    }
}

// Второй вход монитора: тот же монитор подключён дважды — напрямую и через DisplayLink. Ошибочная пометка хуже никакой: подозрение строгое,
// а решение владельца относится к паре только по обоим ключам.

@Suite("Второй вход монитора: строгое подозрение и решение владельца")
struct DuplicateSuspicionTests {
    private let links = DisplayConnections.classify(Fixture.newTriple(), outputs: Fixture.newTripleOutputs)

    private func suspects(_ snapshot: DisplaySnapshot, _ connections: [UInt32: DisplayConnection]? = nil, decisions: [DuplicateDecision] = []) -> [DuplicateSuspect] {
        DuplicateSuspicion.suspects(in: snapshot, connections: connections ?? links, decisions: decisions)
    }

    @Test("Новый тройной: ноутбук, левая и средняя — напрямую; правая и второй вход средней — через драйвер (у них своих выходов нет)")
    func newTripleClassified() {
        #expect(links == [1: .direct, 2: .direct, 3: .direct, 5: .driver, 6: .driver], "\(links)")
    }

    @Test("Второй вход владельца: «TriFold-M» через DisplayLink (серийный 76) — второй вход настоящей средней (напрямую, серийный 0); решения нет")
    func ownersPhantomSuspected() throws {
        let found = suspects(Fixture.newTripleSnapshot())
        let suspect = try #require(found.first)
        #expect(found.count == 1)
        #expect(suspect.duplicate.runtimeID == 5 && suspect.original.runtimeID == 2, "\(suspect.duplicate.runtimeID) → \(suspect.original.runtimeID)")
        #expect(suspect.isUndecided)
        // Спрятанный (повтор средней) на рабочем столе не стоит — подозревать некого.
        let hidden = Fixture.newTripleSnapshot(phantomMirrorOf: 2, phantomNamed: false)
        #expect(suspects(hidden, DisplayConnections.classify(hidden.displays, outputs: Fixture.newTripleOutputs)).isEmpty)
        // Прежний набор: три панели с разными именами — подозрений нет.
        #expect(suspects(Fixture.good(), DisplayConnections.classify(Fixture.good().displays, outputs: [
            NativeOutput(vendor: 0x9E5, model: 0x1D34, serial: 3), NativeOutput(vendor: 0x9E5, model: 0x1D34, serial: 3),
        ])).isEmpty)
    }

    @Test("Любое «неизвестно» в паре — подозрения нет: видеовыходы не прочитаны, числа не сходятся, сведений нет вовсе")
    func unknownNeverSuspects() {
        let snapshot = Fixture.newTripleSnapshot()
        #expect(suspects(snapshot, DisplayConnections.classify(snapshot.displays, outputs: nil)).isEmpty)
        var mixed = links
        mixed[5] = .unknown
        #expect(suspects(snapshot, mixed).isEmpty, "у второго входа «неизвестно»")
        mixed = links
        mixed[2] = .unknown
        #expect(suspects(snapshot, mixed).isEmpty, "у средней «неизвестно»")
        #expect(suspects(snapshot, [:]).isEmpty, "без сведений о подключении — тоже нет")
    }

    @Test("Трое одноимённых одного производителя — кто чей второй вход, не понять: подозрения нет")
    func threeSameNamedNone() {
        let third = Fixture.newPanel(id: 7, name: "TriFold-M", serial: 77, unit: 8, origin: CGPoint(x: 4808, y: -1440))
        let snapshot = DisplaySnapshot(capturedAt: Date(), displays: Fixture.newTriple() + [third], mainID: 1)
        var kinds = links
        kinds[7] = .driver
        #expect(suspects(snapshot, kinds).isEmpty)
    }

    @Test("«TriFold-M» другого производителя — другой монитор; оба напрямую — близнецы; одинаковые ключи — тоже нет")
    func otherVendorNone() {
        let stranger = ObservedDisplay(
            runtimeID: 5, evidence: DisplayEvidence(name: "TriFold-M", vendor: 0x1E6D, model: Fixture.newModel, serial: 76, unit: 2, isBuiltin: false),
            isActive: true, bounds: CGRect(x: -4152, y: -2160, width: 1280, height: 720), mode: Fixture.panelMode(1280, 720))
        let other = DisplaySnapshot(
            capturedAt: Date(), displays: [Fixture.builtin(), Fixture.newMiddle(), Fixture.newLeft(), stranger, Fixture.newRight()], mainID: 1)
        #expect(suspects(other).isEmpty, "другой производитель — своя группа из одного")
        var both = links
        both[5] = .direct
        #expect(suspects(Fixture.newTripleSnapshot(), both).isEmpty, "оба напрямую — близнецы, а не второй вход")
        var sameKey = Fixture.phantom()
        sameKey.evidence.serial = 0
        let twins = DisplaySnapshot(
            capturedAt: Date(), displays: [Fixture.builtin(), Fixture.newMiddle(), Fixture.newLeft(), sameKey, Fixture.newRight()], mainID: 1)
        #expect(suspects(twins).isEmpty, "один ключ на двоих — кто есть кто, не понять")
    }

    @Test("Решение относится к паре только по обоим ключам: с другим оригиналом или наоборот — не решено")
    func decisionNeedsBothKeys() {
        let snapshot = Fixture.newTripleSnapshot()
        let otherOriginal = DuplicateDecision(duplicate: Fixture.phantom().key, original: Fixture.middle().key, hide: true, decidedAt: Date())
        #expect(suspects(snapshot, decisions: [otherOriginal]).first?.isUndecided == true, "решение о паре с прежней средней")
        let reversed = DuplicateDecision(duplicate: Fixture.newMiddle().key, original: Fixture.phantom().key, hide: true, decidedAt: Date())
        #expect(suspects(snapshot, decisions: [reversed]).first?.isUndecided == true, "решение о паре наоборот")
        #expect(suspects(snapshot, decisions: [Fixture.hidePhantom()]).first?.decision == Fixture.hidePhantom())
        #expect(suspects(snapshot, decisions: [Fixture.hidePhantom(false)]).first?.decision?.hide == false, "«это другой монитор» — тоже решение")
    }

    @Test("Решение «прятать»: что спрятать, спрятан ли, кого не считать в наборе — только пока оригинал на рабочем столе")
    func hidesFollowTheDecision() {
        let decision = Fixture.hidePhantom()
        let visible = Fixture.newTripleSnapshot()
        #expect(DuplicateHides.pending(snapshot: visible, decisions: [decision], assignments: Fixture.newSlots) == [Fixture.hideStep])
        #expect(DuplicateHides.pending(snapshot: visible, decisions: [decision]).first?.masterSlot == nil, "без реестра места нет")
        #expect(DuplicateHides.pending(snapshot: visible, decisions: [Fixture.hidePhantom(false)]).isEmpty, "«не прятать» — не прячем")
        #expect(!DuplicateHides.isHidden(decision, in: visible))
        #expect(DuplicateHides.excludedKeys(in: visible, decisions: [decision]) == [Fixture.phantom().key])

        for named in [true, false] {
            let hidden = Fixture.newTripleSnapshot(phantomMirrorOf: 2, phantomNamed: named)
            #expect(DuplicateHides.isHidden(decision, in: hidden), "повтор средней (имя: \(named)) — спрятан")
            #expect(DuplicateHides.pending(snapshot: hidden, decisions: [decision]).isEmpty, "спрятан — шагов нет")
            #expect(DuplicateHides.hiddenCount(in: hidden, decisions: [decision]) == 1)
        }
        // Повтор не той панели — не спрятан.
        let ofLeft = Fixture.newTripleSnapshot(phantomMirrorOf: 3, phantomNamed: false)
        #expect(!DuplicateHides.isHidden(decision, in: ofLeft))
        // Настоящей средней нет (DisplayLink поднялся раньше): прятать не за кого, и второй вход в наборе.
        let noMiddle = DisplaySnapshot(capturedAt: Date(), displays: Fixture.newTriple().filter { $0.runtimeID != 2 }, mainID: 1)
        #expect(DuplicateHides.pending(snapshot: noMiddle, decisions: [decision]).isEmpty)
        #expect(DuplicateHides.excludedKeys(in: noMiddle, decisions: [decision]).isEmpty)
        #expect(DuplicateHides.rememberedKeys([decision, Fixture.hidePhantom(false)]) == [Fixture.phantom().key])
    }
}
