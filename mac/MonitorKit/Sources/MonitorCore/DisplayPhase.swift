import CoreGraphics
import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Договор между слоем экранов и слоем окон. Слой экранов ПУБЛИКУЕТ фазы, слой окон их ЧИТАЕТ и сам решает,
// когда снимать и когда возвращать окна. Слои друг друга не знают: общие только эти значения.
//
//   .unstable   на ПЕРВЫЙ же колбэк о смене экранов, без задержки: снимки окон замораживаются раньше,
//               чем macOS сгребёт окна на оставшийся экран.
//   .verified   раскладка экранов подтверждена (применена нами или уже была верной): окна можно возвращать
//               и снова снимать. `isComplete == false` — набор неполный (ждём остальные экраны).
//   .degraded   раскладку подтвердить не удалось (набор неизвестен, macOS вернула своё, ошибка записи).
// ═══════════════════════════════════════════════════════════════════════════════

/// Где экран сейчас: номер для текущего подключения и границы в общем пространстве точек
/// (начало — левый верхний угол главного экрана, ось Y вниз; экраны выше главного имеют отрицательный Y).
public struct DisplayGeometry: Sendable, Equatable, Codable {
    /// `CGDirectDisplayID` на момент проверки. Меняется при каждом переподключении DisplayLink-панели: ключом быть не может.
    public var runtimeID: UInt32
    public var bounds: CGRect

    public init(runtimeID: UInt32, bounds: CGRect) {
        self.runtimeID = runtimeID
        self.bounds = bounds
    }
}

/// Подтверждённое состояние экранов. Номер эпохи растёт при каждой новой подтверждённой раскладке
/// (в том числе когда недостающий экран пришёл позже).
public struct DisplayEpoch: Sendable, Equatable {
    public var number: Int
    /// Отпечаток набора активных экранов (SHA-256 от отсортированных ключей).
    public var fingerprint: String
    /// Набор полный: все экраны профиля на месте.
    public var isComplete: Bool
    public var slots: [SlotID: DisplayGeometry]

    public init(number: Int, fingerprint: String, isComplete: Bool, slots: [SlotID: DisplayGeometry]) {
        self.number = number
        self.fingerprint = fingerprint
        self.isComplete = isComplete
        self.slots = slots
    }
}

public enum DisplayPhase: Sendable, Equatable {
    case unstable(since: Date)
    case verified(DisplayEpoch)
    case degraded(reason: String)
}
