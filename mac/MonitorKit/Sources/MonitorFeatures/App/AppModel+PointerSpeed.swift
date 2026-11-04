import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Скорость курсора выше максимума: переключатель и ползунок в «Настройках». Выбор хранится в `settings.json`; в систему его
// передаёт слой (`PointerSpeedControlling`), по очереди и только последний: пока ползунок тянут, слой видит каждое положение, а
// модель не плодит передач (одна идёт, выбор мог смениться — после неё уйдёт ещё одна, с последним значением). Файл настроек
// пишется один раз в конце движения, как у затемнения и стекла.
//
// Пока ступень включена (и только пока), раз в несколько секунд идёт сверка (`pointerSpeedWatch`): после сна система возвращает свою
// скорость, а владелец может переставить ползунок в «Системных настройках». Выход из программы убирает ступень (`stopPointerSpeed`).
// ═══════════════════════════════════════════════════════════════════════════════

extension AppModel {
    /// Как часто сверять ступень с системой; после отказа реже: повторять его каждые пять секунд незачем.
    static let pointerSpeedCheckPause: Duration = .seconds(5)
    static let pointerSpeedCheckPauseAfterFailure: Duration = .seconds(30)

    public func setPointerSpeedEnabled(_ enabled: Bool) {
        guard settings.pointerSpeed.enabled != enabled else { return }
        settings.pointerSpeed.enabled = enabled
        settingsStore.save(settings)
        pointerSpeedNeedsSave = false
        pushPointerSpeed()
        updatePointerSpeedWatch()
    }

    /// Прибавка, процентов (приводится к шагу и пределам). `persist: false` — пока ползунок тянут: слой видит каждое положение, а
    /// файл настроек пишется один раз в конце (`persistPointerSpeed`).
    public func setPointerSpeedPercent(_ percent: Double, persist: Bool = true) {
        guard percent.isFinite else { return }
        let range = PointerSpeedSetting.range
        let value = PointerSpeedSetting.clamped(Int(min(max(percent, Double(range.lowerBound)), Double(range.upperBound)).rounded()))
        guard value != settings.pointerSpeed.percent else {
            if persist { persistPointerSpeed() }
            return
        }
        settings.pointerSpeed.percent = value
        if persist {
            settingsStore.save(settings)
            pointerSpeedNeedsSave = false
        } else {
            pointerSpeedNeedsSave = true
        }
        // Выключенной ступени сила ни к чему: слой узнает её при включении.
        if settings.pointerSpeed.enabled { pushPointerSpeed() }
    }

    /// Записывает прибавку в файл настроек, если она менялась без записи (конец движения ползунка).
    public func persistPointerSpeed() {
        guard pointerSpeedNeedsSave else { return }
        settingsStore.save(settings)
        pointerSpeedNeedsSave = false
    }

    /// «Повторить» после отказа.
    public func retryPointerSpeed() { pushPointerSpeed() }

    /// Идёт ли ещё что-то, что надо убрать при выходе: ступень включена, стоит в системе или слой сейчас её ставит или убирает
    /// (включили и сразу выключили — выключающая передача ещё в пути, и выход обязан её дождаться).
    public var pointerSpeedNeedsCleanup: Bool {
        guard pointerSpeed != nil else { return false }
        if settings.pointerSpeed.enabled || pointerSpeedTask != nil { return true }
        switch pointerSpeedState {
        case .off, .legacyHelperRunning: return false
        case .active, .needsMaximum, .failed: return true
        }
    }

    /// Передаёт слою выбор владельца. Одна передача за раз; сменился выбор посреди неё — после неё идёт следующая, уже с последним.
    func pushPointerSpeed() {
        guard let pointerSpeed, !pointerSpeedStopped else { return }
        pointerSpeedDirty = true
        guard pointerSpeedTask == nil else { return }
        pointerSpeedGeneration += 1
        let generation = pointerSpeedGeneration
        pointerSpeedTask = Task { [weak self] in
            while let self, self.pointerSpeedDirty, !Task.isCancelled {
                self.pointerSpeedDirty = false
                let state = await pointerSpeed.configure(self.settings.pointerSpeed)
                guard !Task.isCancelled else { break }
                // Выбор мог смениться, пока слой отвечал: промежуточный итог не показываем, ждём итога по последнему выбору.
                if !self.pointerSpeedDirty { self.pointerSpeedState = state }
            }
            // Хвост отменённого цикла ручку нового цикла не трогает.
            if let self, self.pointerSpeedGeneration == generation { self.pointerSpeedTask = nil }
        }
    }

    /// Запуск: слою уходит сохранённый выбор (выключенному — только чтобы убрать то, что осталось от прежнего запуска); если ступень
    /// включена, начинается сверка.
    func startPointerSpeed() {
        guard pointerSpeed != nil else { return }
        pointerSpeedStopped = false
        pushPointerSpeed()
        updatePointerSpeedWatch()
    }

    /// Сколько ждать до следующей сверки: после отказа реже.
    var pointerSpeedPause: Duration {
        if case .failed = pointerSpeedState { return Self.pointerSpeedCheckPauseAfterFailure }
        return Self.pointerSpeedCheckPause
    }

    /// Сверка нужна, только пока ступень включена: выключенной PANO будить себя раз в пять секунд незачем (в простое она спит).
    func updatePointerSpeedWatch() {
        guard pointerSpeed != nil, started, !pointerSpeedStopped else { return }
        guard settings.pointerSpeed.enabled else {
            pointerSpeedWatch?.cancel()
            pointerSpeedWatch = nil
            return
        }
        guard pointerSpeedWatch == nil else { return }
        pointerSpeedWatch = Task { [weak self] in
            while !Task.isCancelled {
                // На время сна модель держится слабой ссылкой, как у остальных таймеров модели: сверка её не удерживает.
                guard let wait = self.map({ (sleep: $0.time.sleep, pause: $0.pointerSpeedPause) }) else { return }
                do { try await wait.sleep(wait.pause) } catch { return }
                guard let self, !Task.isCancelled, self.settings.pointerSpeed.enabled, self.pointerSpeedTask == nil,
                      let pointerSpeed = self.pointerSpeed else { continue }
                let state = await pointerSpeed.refresh()
                // Пока слой отвечал, владелец мог сменить выбор: тогда итог принадлежит уже не этой сверке.
                if !Task.isCancelled, self.pointerSpeedTask == nil, !self.pointerSpeedDirty, self.settings.pointerSpeed.enabled {
                    self.pointerSpeedState = state
                }
            }
        }
    }

    /// Выход из программы (в том числе «Перезапустить», обновление и выход из системы): ступень уходит вместе с PANO. Не дольше `limit`:
    /// зависшая система не должна держать выход (запись «систему менял я» остаётся, и следующий запуск довершит возврат).
    public func stopPointerSpeed(limit: Duration = .seconds(5)) async {
        // Ползунок могли бросить, не отпустив (клавиатура, озвучка): выбор уходит в файл, пока программа ещё жива.
        persistPointerSpeed()
        // Окно ещё отзывается на нажатия, пока система ждёт ответа: после «стоп» ступень обратно не ставится.
        pointerSpeedStopped = true
        pointerSpeedWatch?.cancel()
        pointerSpeedWatch = nil
        pointerSpeedTask?.cancel()
        pointerSpeedTask = nil
        pointerSpeedGeneration += 1
        guard let pointerSpeed else { return }
        // Слой отвечает по очереди: `stop` встанет за передачей, которая могла идти, и вернёт всё уже после неё.
        if let state = await answer(within: limit, { await pointerSpeed.stop() }) { pointerSpeedState = state }
    }

    /// Ответ слоя, но не дольше `limit`: кто раньше — слой или срок.
    private func answer<Value: Sendable>(within limit: Duration, _ work: @escaping @Sendable () async -> Value) async -> Value? {
        await withCheckedContinuation { continuation in
            let first = FirstAnswer(continuation)
            let timer = Task {
                try? await Task.sleep(for: limit)
                first.give(nil)
            }
            Task {
                first.give(await work())
                timer.cancel()
            }
        }
    }
}

/// Один ответ из двух: слой успел или вышел срок. Второй уже ничего не делает.
private final class FirstAnswer<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value?, Never>?

    init(_ continuation: CheckedContinuation<Value?, Never>) { self.continuation = continuation }

    func give(_ value: Value?) {
        lock.lock()
        defer { lock.unlock() }
        continuation?.resume(returning: value)
        continuation = nil
    }
}
