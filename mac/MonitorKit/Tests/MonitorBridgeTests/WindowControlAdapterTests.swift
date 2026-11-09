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
        let first = try #require(profile.activeArrangement)
        let window = ArrangementWindow(
            id: record.id.uuidString, slot: "левая", fraction: CGRect(x: 0, y: 0, width: 0.25, height: 0.4), bundleID: "app.test")
        #expect(infos == [WindowProfileInfo(
            setID: "set-1", pinnedCount: 1, pinnedAt: t0,
            arrangements: [ArrangementInfo(id: first.id, name: "Первый", windows: [window], savedAt: t0, isActive: true)], slots: ["левая"])])
    }

    @Test("Призраки: записи слоя окон становятся призраками холста — те же номера, экраны, доли, закрепление, состояние и приложение (для значка)")
    func ghostsMapping() async throws {
        let backend = FakeWindowBackend()
        let first = UUID(), second = UUID(), third = UUID()
        backend.set(ghosts: [
            GhostRecord(id: first.uuidString, slot: "правая", frac: CGRect(x: 0, y: 0, width: 0.5, height: 0.49), isPinned: true, state: .inPlace, bundleID: "com.example.mail"),
            GhostRecord(id: second.uuidString, slot: "средняя", frac: CGRect(x: 0.7, y: 0.1, width: 0.26, height: 0.5), isPinned: true, state: .willMove, bundleID: "com.example.chat"),
            GhostRecord(id: third.uuidString, slot: "левая", frac: CGRect(x: 0.04, y: 0.06, width: 0.58, height: 0.88), isPinned: false, state: .waiting, bundleID: "com.example.notes"),
        ])
        let ghosts = await WindowControlAdapter(backend: backend).ghosts()
        #expect(ghosts == [
            WindowGhost(id: first.uuidString, slot: "правая", fraction: CGRect(x: 0, y: 0, width: 0.5, height: 0.49), state: .inPlace, isPinned: true, bundleID: "com.example.mail"),
            WindowGhost(id: second.uuidString, slot: "средняя", fraction: CGRect(x: 0.7, y: 0.1, width: 0.26, height: 0.5), state: .willMove, isPinned: true, bundleID: "com.example.chat"),
            WindowGhost(id: third.uuidString, slot: "левая", fraction: CGRect(x: 0.04, y: 0.06, width: 0.58, height: 0.88), state: .waiting, isPinned: false, bundleID: "com.example.notes"),
        ])
        #expect(await WindowControlAdapter(backend: FakeWindowBackend()).ghosts().isEmpty, "записей нет — призраков нет")
    }

    @Test("Рабочие столы: адаптер отдаёт окну то, что слой окон знает сейчас, переведённым; слой ничего не знает — пусто, у себя адаптер не помнит")
    func desksFromTheBackend() async throws {
        let backend = FakeWindowBackend()
        let adapter = WindowControlAdapter(backend: backend)
        #expect(await adapter.desks() == .empty, "слой ничего не сказал — столов нет")
        backend.set(desks: DesksReport(source: .exact, screens: [
            ScreenDesks(slot: "правая", desktops: [
                DeskEntry(id: "r1", number: 1, isCurrent: true, apps: [AppCount(bundleID: "com.example.mail", windows: 2)]),
                DeskEntry(id: "r2", number: 2, apps: [AppCount(bundleID: "com.example.chat", windows: 1)]),
            ]),
        ], windows: [DeskWindowEntry(number: 41, slot: "правая", frame: CGRect(x: 2100, y: -1400, width: 900, height: 700), desktopID: "r1", bundleID: "com.example.mail", order: 0)]))
        let desks = await adapter.desks()
        #expect(desks.source == .exact)
        #expect(desks.screens.first?.currentApps == [AppOnScreen(bundleID: "com.example.mail", windows: 2)])
        #expect(desks.screens.first?.elsewhereApps == [AppOnScreen(bundleID: "com.example.chat", windows: 1)])
        #expect(desks.windows.map(\.id) == ["41"])
        backend.set(desks: .empty)
        #expect(await adapter.desks() == .empty, "слой забыл столы — адаптер ничего не помнит у себя")
    }

    @Test("Окно программы открыто или закрыто — это доходит до слоя окон как есть, по порядку")
    func desksWatchedReachesTheLayer() async {
        let backend = FakeWindowBackend()
        let adapter = WindowControlAdapter(backend: backend)
        await adapter.setDesksWatched(true)
        await adapter.setDesksWatched(false)
        await adapter.setDesksWatched(true)
        #expect(backend.watched == [true, false, true])
        #expect(backend.calls.isEmpty, "это не действие владельца")
    }

    @Test("Одинаковые состояния подряд окну не рассылаются: слой отдаёт состояние каждый такт, а окно перечитывало бы холст и файл окон впустую")
    func sameStateIsNotRebroadcast() async throws {
        let backend = FakeWindowBackend()
        let adapter = WindowControlAdapter(backend: backend)
        adapter.start()
        let received = Locked<[WindowLayerState]>([])
        let updates = adapter.stateUpdates()
        let collector = Task { for await state in updates { received.withLock { $0.append(state) } } }
        defer { collector.cancel() }
        func waitFor(_ condition: (WindowLayerState) -> Bool) async {
            for _ in 0..<200 where !received.withLock({ $0.contains(where: condition) }) { try? await Task.sleep(for: .milliseconds(5)) }
        }

        backend.emit(MonitorWindows.WindowStatus(profileRecords: 5, desksRevision: 1))
        await waitFor { $0.counts.saved == 5 }
        for _ in 0..<3 {
            backend.emit(MonitorWindows.WindowStatus(profileRecords: 5, desksRevision: 1))  // такт: ничего не изменилось
            try await Task.sleep(for: .milliseconds(20))
        }
        _ = await adapter.saveWindows(pinned: true)  // действие тоже переспрашивает состояние — оно то же
        try await Task.sleep(for: .milliseconds(20))
        backend.emit(MonitorWindows.WindowStatus(profileRecords: 5, desksRevision: 2))  // сменился стол — это новость
        await waitFor { $0.desksRevision == 2 }
        let states = received.withLock { $0 }
        #expect(states.filter { $0.counts.saved == 5 && $0.desksRevision == 1 }.count == 1, "одинаковое — один раз: \(states.map(\.desksRevision))")
        #expect(states.contains { $0.desksRevision == 2 })
        adapter.stop()
    }

    @Test("Перенос призрака: слой получает запись, экран и доли; отказ слоя — понятное «не удалось»; кривой номер до слоя не доходит")
    func moveGhost() async throws {
        let backend = FakeWindowBackend()
        let adapter = WindowControlAdapter(backend: backend)
        let id = UUID()
        let target = GhostPlacement(slot: "правая", fraction: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
        let moved = await adapter.moveGhost(id.uuidString, to: target)
        #expect(moved.kind == .done, "\(moved)")
        #expect(backend.calls == ["movePlacement(\(id.uuidString), правая, 0.1,0.2,0.3,0.4)"], "\(backend.calls)")

        backend.set(movePlacementResult: false)
        let refused = await adapter.moveGhost(id.uuidString, to: target)
        #expect(refused.kind == .failed && refused.message?.contains("не удалось сохранить") == true, "\(refused)")

        let before = backend.calls.count
        let wrong = await adapter.moveGhost("не номер", to: target)
        #expect(wrong.kind == .failed)
        #expect(backend.calls.count == before, "слою кривой номер не отдаётся")
    }

    @Test("Удаление окон набора: слой удалил — «готово», окон для набора не было — «нечего»")
    func deleteWindows() async throws {
        let backend = FakeWindowBackend()
        let adapter = WindowControlAdapter(backend: backend)
        backend.set(deleteResult: true)
        #expect(await adapter.deleteWindows(setID: "abc") == .done())
        backend.set(deleteResult: false)
        #expect(await adapter.deleteWindows(setID: "abc") == .nothingToDo)
        #expect(backend.calls == ["deleteProfile(abc)", "deleteProfile(abc)"])
    }

    @Test("Ход возврата: идущий возврат виден как «возвращаю N из M» и важнее прежнего итога; кончился — снова итог")
    func restoringProgress() async throws {
        let backend = FakeWindowBackend()
        let adapter = WindowControlAdapter(backend: backend)
        adapter.start()
        let result = summary(at: t0, moved: 3)
        backend.emit(MonitorWindows.WindowStatus(epoch: 4, profileRecords: 9, lastRestore: result, canUndo: true))
        _ = await waitForState(adapter) { $0.canUndo }
        backend.emit(MonitorWindows.WindowStatus(epoch: 4, profileRecords: 9, lastRestore: result, canUndo: true, restoring: RestoreProgress(done: 2, total: 5)))
        let running = await waitForState(adapter) { $0.status == .restoring(done: 2, total: 5) }
        #expect(running?.status == .restoring(done: 2, total: 5), "\(running as Any)")
        backend.emit(MonitorWindows.WindowStatus(epoch: 4, profileRecords: 9, lastRestore: result, canUndo: true))
        let finished = await waitForState(adapter) { $0.status == .restored(placed: 3, total: 3, reasons: [], at: t0) }
        #expect(finished != nil, "после возврата — снова итог")
        adapter.stop()
    }

    @Test("Итог «вернула» принадлежит набору экранов: подтвердился другой набор — прежний итог не показывается; тот же набор подтвердился снова — остаётся")
    func restoreOutcomeBelongsToSet() async throws {
        let backend = FakeWindowBackend()
        let adapter = WindowControlAdapter(backend: backend)
        adapter.start()
        let result = summary(at: t0, moved: 3)
        // Каждое состояние несёт свою метку (`profileRecords`): ждём именно его, а не «первое попавшееся».
        func emit(_ marker: Int, fingerprint: String?, epoch: Int?, lastRestore: RestoreSummary?) {
            backend.emit(MonitorWindows.WindowStatus(
                epoch: epoch, profileRecords: marker, lastRestore: lastRestore, canUndo: lastRestore != nil, fingerprint: fingerprint))
        }

        emit(11, fingerprint: "набор-A", epoch: 4, lastRestore: result)
        let first = await waitForState(adapter) { $0.counts.saved == 11 }
        #expect(first?.status == .restored(placed: 3, total: 3, reasons: [], at: t0))

        // Тот же набор подтвердился снова (другой номер эпохи — сон, помеха): итог про него остаётся.
        emit(12, fingerprint: "набор-A", epoch: 5, lastRestore: result)
        let again = await waitForState(adapter) { $0.counts.saved == 12 }
        #expect(again?.status == .restored(placed: 3, total: 3, reasons: [], at: t0), "\(again as Any)")

        // Экраны меняются («неустойчиво», набора нет): итог пока остаётся.
        emit(13, fingerprint: nil, epoch: nil, lastRestore: result)
        let unstable = await waitForState(adapter) { $0.counts.saved == 13 }
        #expect(unstable?.status == .restored(placed: 3, total: 3, reasons: [], at: t0))

        // Подтвердился другой набор, окна в нём ещё не возвращали: итог про прежний набор не показываем.
        emit(14, fingerprint: "набор-B", epoch: 6, lastRestore: result)
        let other = await waitForState(adapter) { $0.counts.saved == 14 }
        #expect(other?.status == .idle, "\(other as Any)")

        // И даже если слой снова отдаст тот же старый итог, он не вернётся.
        emit(15, fingerprint: "набор-B", epoch: 6, lastRestore: result)
        let stillHidden = await waitForState(adapter) { $0.counts.saved == 15 }
        #expect(stillHidden?.status == .idle)

        // Новый возврат уже в наборе B — показывается.
        emit(16, fingerprint: "набор-B", epoch: 6, lastRestore: summary(at: t0.addingTimeInterval(30), moved: 2))
        let fresh = await waitForState(adapter) { $0.counts.saved == 16 }
        #expect(fresh?.status == .restored(placed: 2, total: 2, reasons: [], at: t0.addingTimeInterval(30)))
        adapter.stop()
    }

    @Test("Итог впервые увиден, когда набор не подтверждён (промежуточное состояние потеряно): он не залипает, а скрывается при первом подтверждённом наборе")
    func restoreOutcomeSeenWithoutSetDoesNotStick() async throws {
        let backend = FakeWindowBackend()
        let adapter = WindowControlAdapter(backend: backend)
        adapter.start()
        let result = summary(at: t0, moved: 3)
        backend.emit(MonitorWindows.WindowStatus(epoch: nil, profileRecords: 21, lastRestore: result, canUndo: true, fingerprint: nil))
        let blind = await waitForState(adapter) { $0.counts.saved == 21 }
        #expect(blind?.status == .restored(placed: 3, total: 3, reasons: [], at: t0), "пока набора нет, итог показан")
        backend.emit(MonitorWindows.WindowStatus(epoch: 7, profileRecords: 22, lastRestore: result, canUndo: false, fingerprint: "набор-C"))
        let confirmed = await waitForState(adapter) { $0.counts.saved == 22 }
        #expect(confirmed?.status == .idle, "итог неизвестно какого набора скрыт: \(confirmed as Any)")
        adapter.stop()
    }
}
