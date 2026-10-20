import Foundation
import MonitorBridge
import MonitorFeatures
import MonitorWindows
import Testing

@Suite("Слой окон для окна программы: поток состояний и действия", .timeLimit(.minutes(1)))
struct WindowControlAdapterTests {
    private let t0 = Date(timeIntervalSince1970: 1_760_000_000)

    private func summary(at: Date, moved: Int = 0, dryRun: Bool = false, origin: String = "manual") -> RestoreSummary {
        RestoreSummary(at: at, origin: origin, dryRun: dryRun, moved: moved)
    }

    /// Ждёт, пока в потоке появится состояние, подходящее условию (задачи адаптера идут отдельно).
    private func waitForState(
        _ adapter: WindowControlAdapter, _ condition: @escaping @Sendable (WindowLayerState) -> Bool
    ) async -> WindowLayerState? {
        var iterator = adapter.stateUpdates().makeAsyncIterator()
        for _ in 0..<200 {
            if let state = await iterator.next(), condition(state) { return state }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return nil
    }

    @Test("Первым окно получает текущее состояние; изменения слоя доходят по порядку")
    func stateFlow() async throws {
        let backend = FakeWindowBackend()
        let adapter = WindowControlAdapter(backend: backend)
        adapter.start()
        var iterator = adapter.stateUpdates().makeAsyncIterator()
        let first = await iterator.next()
        #expect(first?.status == .idle && first?.hasProfile == false)
        backend.emit(MonitorWindows.WindowStatus(profileRecords: 9))
        let state = await waitForState(adapter) { $0.hasProfile }
        #expect(state?.counts.saved == 9)
        adapter.stop()
    }

    @Test("«Отменить» доступно, пока слой окон хранит журнал отмены; итог «вернула 3» не пропадает после проверки, что всё на месте")
    func undoAvailability() async throws {
        let backend = FakeWindowBackend()
        let adapter = WindowControlAdapter(backend: backend)
        adapter.start()
        // Окна вернулись: слой хранит журнал отмены.
        backend.emit(MonitorWindows.WindowStatus(profileRecords: 9, lastRestore: summary(at: t0, moved: 3), canUndo: true))
        let restored = await waitForState(adapter) { $0.canUndo }
        #expect(restored?.status == .restored(placed: 3, total: 3, reasons: [], at: t0))
        // Через три секунды проход-проверка нашёл всё на месте: итог «вернула 3» остаётся, отменять по-прежнему можно.
        backend.emit(MonitorWindows.WindowStatus(
            profileRecords: 9, lastRestore: summary(at: t0.addingTimeInterval(3), moved: 0, origin: "verification"), canUndo: true))
        let checked = await waitForState(adapter) { _ in true }
        #expect(checked?.canUndo == true)
        #expect(checked?.status == .restored(placed: 3, total: 3, reasons: [], at: t0))
        // Владелец нажал «Отменить»: слой очистил журнал.
        backend.set(undo: UndoReport(outcome: .undone))
        backend.emit(MonitorWindows.WindowStatus(profileRecords: 9, lastRestore: summary(at: t0, moved: 3), canUndo: false))
        let result = await adapter.undo()
        #expect(result.kind == .done)
        let undone = await waitForState(adapter) { !$0.canUndo }
        #expect(undone != nil)
        adapter.stop()
    }

    @Test("Сухой прогон в режиме тени состояние «вернула» не меняет: ничего не возвращалось")
    func shadowDryRunDoesNotClaimRestore() async throws {
        let backend = FakeWindowBackend()
        let adapter = WindowControlAdapter(backend: backend)
        adapter.start()
        backend.emit(MonitorWindows.WindowStatus(profileRecords: 9, lastRestore: summary(at: t0, moved: 0, dryRun: true)))
        let state = await waitForState(adapter) { $0.hasProfile }
        #expect(state?.status == .idle && state?.canUndo == false)
        adapter.stop()
    }

    @Test("Переключатель автовосстановления: включено — окна возвращаются сами, выключено — режим тени")
    func autoRestoreSwitchesMode() async throws {
        let backend = FakeWindowBackend()
        let adapter = WindowControlAdapter(backend: backend)
        await adapter.setAutoRestore(true)
        await adapter.setAutoRestore(false)
        #expect(backend.modes == [.active, .shadow])
    }

    @Test("«Сохранить окна»: просьба закрепить уходит слою, итог переведён; состояние обновлено")
    func saveWindows() async throws {
        let backend = FakeWindowBackend()
        let adapter = WindowControlAdapter(backend: backend)
        adapter.start()
        backend.set(save: SaveReport(outcome: .saved, records: 7))
        let result = await adapter.saveWindows(pinned: true)
        #expect(result == .done(count: 7))
        #expect(backend.calls == ["save(pinned: true)"])
        backend.set(save: SaveReport(outcome: .noPermission))
        #expect(await adapter.saveWindows(pinned: true).kind == .refused)
        adapter.stop()
    }

    @Test("«Применить окна»: настоящий и сухой прогон доходят до слоя с нужным признаком; итог переведён")
    func restoreNow() async throws {
        let backend = FakeWindowBackend()
        let adapter = WindowControlAdapter(backend: backend)
        var raw = RestoreReport(outcome: .applied, plan: RestorePlan())
        raw.moved = 3
        backend.set(restore: raw)
        let real = await adapter.restoreNow(dryRun: false)
        #expect(!real.dryRun && real.moved == 3)
        backend.set(restore: RestoreReport(outcome: .noPermission))
        let refused = await adapter.restoreNow(dryRun: true)
        #expect(refused.dryRun && refused.refusal != nil)
        #expect(backend.calls == ["restore(dryRun: false)", "restore(dryRun: true)"])
    }

    @Test("Список профилей читает файл окон: что записано по набору видно рядом с раскладкой; файла нет — пусто")
    func profileInfoFromFile() async throws {
        let dir = TempDir()
        let file = dir.file("windows.json")
        let adapter = WindowControlAdapter(backend: FakeWindowBackend(), windowsFile: file)
        #expect(await adapter.profileInfo().isEmpty, "файла нет — «окон нет», а не ошибка")
        var profile = WindowProfile(fingerprint: "set-1")
        let record = WindowRecord(
            bundleID: "app.test", title: "t", ordinal: 0,
            placement: Placement(frame: CGRect(x: 0, y: 0, width: 500, height: 400), slot: "левая", displayBounds: CGRect(x: 0, y: 0, width: 2000, height: 1000)))
        profile.pin([record], at: t0)
        try WindowsStore(url: file).save(WindowsDocument(profiles: ["set-1": profile]))
        let infos = await adapter.profileInfo()
        #expect(infos == [WindowProfileInfo(setID: "set-1", pinnedCount: 1, pinnedAt: t0)])
    }

    @Test("Холст без призраков, удаление окон набора — «нечего»: пока слой окон этого не отдаёт")
    func placeholdersAreHonest() async throws {
        let adapter = WindowControlAdapter(backend: FakeWindowBackend())
        #expect(await adapter.ghosts().isEmpty)
        #expect(await adapter.profileInfo().isEmpty)
        #expect(await adapter.deleteWindows(setID: "abc") == .nothingToDo)
        let moved = await adapter.moveGhost("1", to: GhostPlacement(slot: "левая", fraction: .zero))
        #expect(moved.kind == .failed)
    }

    @Test("Итог «вернула» принадлежит набору экранов: подтвердилась другая эпоха — прежний итог не показывается, новый возврат — показывается")
    func restoreOutcomeBelongsToEpoch() async throws {
        let backend = FakeWindowBackend()
        let adapter = WindowControlAdapter(backend: backend)
        adapter.start()
        let result = summary(at: t0, moved: 3)
        backend.emit(MonitorWindows.WindowStatus(epoch: 4, profileRecords: 9, lastRestore: result, canUndo: true))
        let restored = await waitForState(adapter) { $0.canUndo }
        #expect(restored?.status == .restored(placed: 3, total: 3, reasons: [], at: t0))

        // Экраны меняются («неустойчиво», эпохи нет): итог пока остаётся.
        backend.emit(MonitorWindows.WindowStatus(epoch: nil, profileRecords: 9, lastRestore: result, canUndo: true))
        let unstable = await waitForState(adapter) { _ in true }
        #expect(unstable?.status == .restored(placed: 3, total: 3, reasons: [], at: t0))

        // Подтвердился другой набор (эпоха 5), окна в нём ещё не возвращали: итог про прежний набор не показываем.
        backend.emit(MonitorWindows.WindowStatus(epoch: 5, profileRecords: 0, lastRestore: result, canUndo: false))
        let other = await waitForState(adapter) { $0.status == .idle }
        #expect(other?.status == .idle, "\(other as Any)")

        // И даже если слой позже снова отдаст тот же старый итог, он не вернётся.
        backend.emit(MonitorWindows.WindowStatus(epoch: 5, profileRecords: 0, lastRestore: result, canUndo: false))
        let again = await waitForState(adapter) { _ in true }
        #expect(again?.status == .idle)

        // Новый возврат уже в эпохе 5 — показывается.
        backend.emit(MonitorWindows.WindowStatus(epoch: 5, profileRecords: 2, lastRestore: summary(at: t0.addingTimeInterval(30), moved: 2), canUndo: true))
        let fresh = await waitForState(adapter) { $0.canUndo }
        #expect(fresh?.status == .restored(placed: 2, total: 2, reasons: [], at: t0.addingTimeInterval(30)))
        adapter.stop()
    }
}
