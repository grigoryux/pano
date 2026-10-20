import Foundation

// ═══════════════════════════════════════════════════════════════════════════════
// Занятость слоёв по отдельности. Общее состояние (`RestoreStatus`) ставит отказы выше работы, поэтому «занято» из него
// выводить нельзя: отказ слоя окон спрятал бы, что слой экранов собирает набор, и наоборот. Кнопки берут занятость каждого
// слоя из его собственного состояния (`ActionContext.displayBusy`, `windowsBusy`).
//
// Переборы без `default`: появится новое состояние слоя — компилятор заставит решить, занято оно или нет.
// ═══════════════════════════════════════════════════════════════════════════════

extension DisplayStatus {
    /// Слой экранов в движении: экраны меняются, набор собирается или раскладка записывается.
    var isBusy: Bool {
        switch self {
        case .settling, .assembling, .applying: true
        case .unavailable, .idle, .applied, .differs, .incomplete, .noProfile, .degraded, .storeCorrupt: false
        }
    }
}

extension WindowStatus {
    /// Слой окон возвращает окна.
    var isBusy: Bool {
        switch self {
        case .restoring: true
        case .unavailable, .idle, .restored, .axUnresponsive: false
        }
    }
}
