import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Скорость курсора выше максимума macOS. Порт к живому слою (`MonitorMac/Pointer/LivePointerSpeed`): он ставит в систему ещё одну,
// более крутую кривую скорости, пока ползунок скорости в «Системных настройках» стоит на максимуме, и убирает её, когда PANO
// выключили или закрыли. Включает ТОЛЬКО владелец (переключатель в «Настройках»); выключенная PANO системы не касается.
// ═══════════════════════════════════════════════════════════════════════════════

public protocol PointerSpeedControlling: Sendable {
    /// Привести систему к выбору владельца. Итог — что стало (в том числе «не вышло» словами).
    func configure(_ setting: PointerSpeedSetting) async -> PointerSpeedState
    /// Сверить систему с последним выбором: после сна, смены ползунка в «Системных настройках» или чужой записи она могла вернуть своё.
    func refresh() async -> PointerSpeedState
    /// Выход из программы: ступень уходит вместе с PANO (а если PANO её не ставила — ничего не меняется).
    func stop() async -> PointerSpeedState
}

/// Подставной слой: запоминает, что у него просили (тесты и листы состояний; в системе ничего не меняется).
public actor FakePointerSpeed: PointerSpeedControlling {
    public private(set) var configurations: [PointerSpeedSetting] = []
    public private(set) var refreshCount = 0
    public private(set) var stopCount = 0
    private var setting = PointerSpeedSetting()
    /// Ответы по порядку; когда кончились — по выбору владельца (включено — `.active`, выключено — `.off`).
    private var scripted: [PointerSpeedState] = []
    private var holding = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init() {}

    /// Следующие ответы слоя (по одному на каждый вызов `configure` или `refresh`).
    public func script(_ states: [PointerSpeedState]) { scripted = states }

    /// Пока включено, `configure` и `stop` застревают после записи вызова, до `release()`: так тест держит слой «посреди ответа».
    public func hold() { holding = true }

    public func release() {
        holding = false
        let pending = waiters
        waiters = []
        for waiter in pending { waiter.resume() }
    }

    public func configure(_ setting: PointerSpeedSetting) async -> PointerSpeedState {
        configurations.append(setting)
        self.setting = setting
        if holding { await withCheckedContinuation { waiters.append($0) } }
        return next()
    }

    public func refresh() -> PointerSpeedState {
        refreshCount += 1
        return next()
    }

    public func stop() async -> PointerSpeedState {
        stopCount += 1
        setting.enabled = false
        if holding { await withCheckedContinuation { waiters.append($0) } }
        return .off
    }

    private func next() -> PointerSpeedState {
        if !scripted.isEmpty { return scripted.removeFirst() }
        return setting.enabled ? .active : .off
    }
}
