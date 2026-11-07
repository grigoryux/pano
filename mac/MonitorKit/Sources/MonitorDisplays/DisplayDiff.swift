import CoreGraphics
import Foundation
import MonitorCore

/// Чем нынешние экраны отличаются от сохранённого профиля: для пункта меню «Показать, что изменится» и для сухого
/// прогона. Ничего не меняет и не проверяет сама система: сравниваются два набора значений.
public struct DisplayDiff: Sendable, Equatable {
    public struct ModeChange: Sendable, Equatable {
        public var from: ModeSpec
        public var to: ModeSpec
    }

    public struct Entry: Sendable, Equatable {
        public var slot: SlotID
        /// Насколько нужно сдвинуть экран: нужное положение минус нынешнее. nil — положение совпадает.
        public var originDelta: CGVector?
        public var modeChange: ModeChange?
        /// Главный экран по профилю и по факту не совпадают.
        public var mainChange: Bool
    }

    /// Только расходящиеся экраны.
    public var entries: [Entry]
    /// Экраны профиля, которых сейчас нет на месте.
    public var missing: [SlotID]
    /// Номера активных экранов, которых нет в профиле (телевизор): их не трогаем, в «разницу» они не входят. Второй вход, который
    /// прячется (`hides`), сюда не входит.
    public var extras: [UInt32]
    /// Вторые входы, которые надо спрятать (решение владельца «прятать», а macOS снова их показала).
    public var hides: [MirrorStep] = []

    /// Разницы нет: все экраны профиля на месте и стоят как в профиле, и прятать нечего.
    public var isEmpty: Bool { entries.isEmpty && missing.isEmpty && hides.isEmpty }

    /// Допуск совпадения положения, точек. Положения в системе целые, допуск нужен лишь от шума округления.
    public static let originTolerance: CGFloat = 0.5

    /// - Parameter hides: что спрятать (`DuplicateHides.pending`); исполнимые по этому снимку и профилю (`DuplicateHides.applicable`) —
    ///   те же, что возьмёт планировщик.
    public static func compare(snapshot: DisplaySnapshot, profile: DisplayProfile, hides: [MirrorStep] = []) -> DisplayDiff {
        var entries: [Entry] = []
        var missing: [SlotID] = []
        for binding in ProfileMatcher.bind(snapshot: snapshot, profile: profile) {
            guard let display = binding.display else {
                missing.append(binding.layout.slot)
                continue
            }
            let wanted = binding.layout
            let dx = wanted.origin.x - display.bounds.origin.x
            let dy = wanted.origin.y - display.bounds.origin.y
            let moved = abs(dx) > originTolerance || abs(dy) > originTolerance
            let modeDiffers = !wanted.mode.isClose(to: display.mode)
            let isMainNow = display.runtimeID == snapshot.mainID
            let mainDiffers = wanted.isMain != isMainNow
            guard moved || modeDiffers || mainDiffers else { continue }
            entries.append(Entry(
                slot: wanted.slot,
                originDelta: moved ? CGVector(dx: dx, dy: dy) : nil,
                modeChange: modeDiffers ? ModeChange(from: display.mode, to: wanted.mode) : nil,
                mainChange: mainDiffers
            ))
        }
        let applicable = DuplicateHides.applicable(hides, snapshot: snapshot, profile: profile)
        let hidden = Set(applicable.map(\.runtimeID))
        let extras = ProfileMatcher.extras(snapshot: snapshot, profile: profile).map(\.runtimeID).filter { !hidden.contains($0) }
        return DisplayDiff(entries: entries.sorted { $0.slot < $1.slot }, missing: missing.sorted(), extras: extras.sorted(), hides: applicable)
    }
}
