import CoreGraphics
import Foundation
import MonitorCore
import MonitorDisplays
import MonitorFeatures
import Testing
@testable import MonitorBridge

// День владельца целиком — настоящие слои на подставной системе — и всё, что они записали в журнал, прогоняется через перевод
// окна. Ловит то, чего заготовка журнала не видит: описания значений Swift в полях (`cg(step: …)`), сырые виды событий.

@Suite("Журнал: события настоящих слоёв читаются по-русски", .timeLimit(.minutes(3)))
struct JournalPipelineContractTests {
    @Test("Переподключение в тени, «Применить сейчас», сон экранов, отказ системы, проверка записи: ни одной сырой строки")
    func everyRealEventReadsAsRussian() async throws {
        let p = Pipeline()
        try await p.prepareSavedDay()
        await p.scramble()
        await p.drive(15)                                          // режим тени: apply.shadow, window.shadow
        _ = await p.call { await p.displayAdapter.applyNow() }     // apply.start, apply.committed, coordinator.verified
        await p.drive(6)
        await p.displayCoordinator.ingest(.power(.screensSleep))
        await p.drive(1)
        await p.displayCoordinator.ingest(.power(.screensWake))
        await p.drive(12)
        await p.displayCoordinator.ingest(.power(.sleep))
        await p.drive(1)
        await p.displayCoordinator.ingest(.power(.wake))
        await p.drive(12)
        let check = await p.call { await p.displayAdapter.checkWrite(.swapNeighbors) }    // write_check.start / done (удача)
        #expect(check.kind == .done, "\(check)")
        await p.drive(25)
        p.world.failNextCommits(1)
        _ = await p.call { await p.displayAdapter.checkWrite(.swapNeighbors) }             // write_check.done (отказ системы)
        await p.drive(25)
        await p.scramble()
        p.world.failNextCommits(1)
        _ = await p.call { await p.displayAdapter.applyNow() }                              // apply.failed со шагом
        await p.drive(15)

        let events = p.log.events
        #expect(events.count > 30, "слои записали мало событий: \(events.count)")
        let kinds = Set(events.map(\.kind))
        for expected in ["apply.shadow", "apply.start", "apply.failed", "write_check.start", "write_check.done", "coordinator.verified", "window.epoch"] {
            #expect(kinds.contains(expected), "сценарий не породил \(expected): \(kinds.sorted())")
        }

        let swiftDescription = #"[A-Za-z_]+\("#   // «cg(step: …)», «notApplied(…)»
        for event in events {
            let entry = JournalPresenter.entry(event, id: 0)
            #expect(!entry.text.contains("."), "вид события без фразы: \(event.kind)")
            for (key, value) in event.fields {
                if case .string(let text) = value {
                    #expect(text.range(of: swiftDescription, options: .regularExpression) == nil, "\(event.kind).\(key) = \(text): описание значения Swift в журнале")
                }
            }
            if let detail = entry.detail {
                #expect(detail.range(of: swiftDescription, options: .regularExpression) == nil, "\(event.kind): \(detail)")
            }
        }
        let failures = events.filter { $0.kind == "apply.failed" }
        #expect(failures.contains { $0.fields["failure"] == .string("cg") && $0.fields["step"] != nil }, "отказ системы записан меткой и шагом")
        let checks = events.filter { $0.kind == "write_check.done" }.map { JournalPresenter.entry($0, id: 0) }
        #expect(checks.contains { $0.tone == .good } && checks.contains { $0.tone == .bad }, "удачная проверка зелёная, отказавшая красная: \(checks.map(\.tone))")
    }
}
