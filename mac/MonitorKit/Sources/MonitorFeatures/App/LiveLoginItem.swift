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
        let status = SMAppService.mainApp.status
        state = LoginItemState(enabled: status == .enabled, needsApproval: status == .requiresApproval)
    }

    public func set(_ on: Bool) {
        let service = SMAppService.mainApp
        var problem: String?
        do {
            if on { try service.register() } else { try service.unregister() }
        } catch {
            problem = "Не получилось: \(error.localizedDescription)"
        }
        // Ждёт разрешения владельца в «Объектах входа» — окно покажет кнопку, которая открывает этот раздел (`openSettings`).
        let needsApproval = service.status == .requiresApproval
        state = LoginItemState(enabled: service.status == .enabled, problem: needsApproval ? nil : problem, needsApproval: needsApproval)
    }

    public func refresh() {
        let status = SMAppService.mainApp.status
        let enabled = status == .enabled
        let needsApproval = status == .requiresApproval
        // Прежняя ошибка остаётся, пока запуск при входе не заработал; «ждёт разрешения» — по тому, что говорит система сейчас.
        state = LoginItemState(enabled: enabled, problem: enabled || needsApproval ? nil : state.problem, needsApproval: needsApproval)
    }
}
