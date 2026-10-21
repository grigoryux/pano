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
