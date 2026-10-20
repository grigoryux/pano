import Foundation
import ServiceManagement

/// «Открывать при входе в Mac» — системный список объектов входа (Системные настройки → Основные → Объекты входа).
/// Правда — у системы: включить можно и там, программа это увидит при `refresh()`.
///
/// Перенесено из DeskOS (`LimitsFeatures/App/LoginItem.swift`, коммит 0e5337c): то же поведение за портом
/// `LoginItemControlling`.
@MainActor
public final class LiveLoginItem: LoginItemControlling {
    public private(set) var state: LoginItemState

    public init() {
        state = LoginItemState(enabled: SMAppService.mainApp.status == .enabled)
    }

    public func set(_ on: Bool) {
        let service = SMAppService.mainApp
        var problem: String?
        do {
            if on { try service.register() } else { try service.unregister() }
        } catch {
            problem = "Не получилось: \(error.localizedDescription)"
        }
        if service.status == .requiresApproval {
            problem = "Осталось разрешить: Системные настройки → Основные → Объекты входа."
        }
        state = LoginItemState(enabled: service.status == .enabled, problem: problem)
    }

    public func refresh() {
        let enabled = SMAppService.mainApp.status == .enabled
        state = LoginItemState(enabled: enabled, problem: enabled ? nil : state.problem)
    }
}
