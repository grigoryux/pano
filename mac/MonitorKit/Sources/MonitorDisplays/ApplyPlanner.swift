import CoreGraphics
import Foundation
import MonitorCore

/// Строит план применения: что сменить в режимах и куда поставить экраны, чтобы получился профиль. Чистая функция:
/// ничего не читает у системы (режимы экранов ей передают) и ничего не меняет.
public enum ApplyPlanner {
    /// - Parameters:
    ///   - availableModes: режимы экранов по номерам; нужны только там, где режим из профиля отличается от нынешнего.
    ///   - allowPartial: разрешить применение, когда части экранов профиля нет (только на сеанс).
    ///   - hides: вторые входы, которые надо спрятать (`DuplicateHides.pending`). Второй вход в расстановке не участвует: ни положения,
    ///     ни «парковки» у него нет — он станет повтором оригинала. Прятанье без оригинала на рабочем столе (или чужое: второй вход сам
    ///     экран профиля) отбрасывается (`DuplicateHides.applicable`).
    public static func plan(
        snapshot: DisplaySnapshot,
        profile: DisplayProfile,
        assignments: [SlotAssignment],
        overrides: [DisplayOverride] = [],
        availableModes: [UInt32: [ModeSpec]] = [:],
        allowPartial: Bool = false,
        hides: [MirrorStep] = []
    ) -> Result<ApplyPlan, ApplyFailure> {
        let mirrorSteps = DuplicateHides.applicable(hides, snapshot: snapshot, profile: profile)
        let hidden = Set(mirrorSteps.map(\.runtimeID))
        let bindings = ProfileMatcher.bind(snapshot: snapshot, profile: profile)
        let present = bindings.compactMap { binding -> (SlotLayout, ObservedDisplay)? in
            guard let display = binding.display else { return nil }
            return (binding.layout, display)
        }
        guard !present.isEmpty else { return .failure(.precondition("ни одного экрана профиля нет на месте")) }
        let missing = bindings.filter { $0.display == nil }
        if !missing.isEmpty && !allowPartial {
            return .failure(.precondition("нет экранов: \(missing.map { $0.layout.slot.rawValue }.joined(separator: ", "))"))
        }

        // Режимы.
        var modeSteps: [ModeStep] = []
        var finalSize: [UInt32: CGSize] = [:]
        for (layout, display) in present {
            if layout.mode.isClose(to: display.mode) {
                finalSize[display.runtimeID] = display.bounds.size
                continue
            }
            guard let (target, substituted) = pickMode(wanted: layout.mode, from: availableModes[display.runtimeID] ?? []) else {
                return .failure(.modeUnavailable(slot: layout.slot, wanted: layout.mode))
            }
            modeSteps.append(ModeStep(runtimeID: display.runtimeID, slot: layout.slot, from: display.mode, to: target, substituted: substituted))
            finalSize[display.runtimeID] = CGSize(width: target.width, height: target.height)
        }

        // Положения: у всех активных экранов названы явно (кроме второго входа, который прячется).
        let active = snapshot.active.filter { !hidden.contains($0.runtimeID) }
        let boundIDs = Set(present.map { $0.1.runtimeID })
        var origins: [UInt32: CGPoint] = [:]
        for (layout, display) in present { origins[display.runtimeID] = layout.origin }
        for display in active where !boundIDs.contains(display.runtimeID) { origins[display.runtimeID] = display.bounds.origin }
        for display in active where finalSize[display.runtimeID] == nil { finalSize[display.runtimeID] = display.bounds.size }

        // Размеры сменились (режим из профиля недоступен или заменён): края больше не сходятся. Перестраиваем расстановку
        // от главного экрана по соседству, как она была в профиле: сторона и смещение вдоль края сохраняются.
        let profileSizes = present.map { layout, display in
            (display.runtimeID, CGSize(width: layout.mode.width, height: layout.mode.height))
        }
        if profileSizes.contains(where: { finalSize[$0.0] != $0.1 }), let relaid = relayout(present: present, finalSize: finalSize) {
            for (id, origin) in relaid { origins[id] = origin }
        }

        var rects = origins.reduce(into: [UInt32: CGRect]()) { result, pair in
            result[pair.key] = CGRect(origin: pair.value, size: finalSize[pair.key] ?? .zero)
        }
        var parked: [UInt32] = []
        if let problem = Arrangement.validate(rects) {
            // Лишние экраны (телевизор) могли оказаться на пути: ставим их справа от всего остального и проверяем заново.
            let extras = active.filter { !boundIDs.contains($0.runtimeID) }.map(\.runtimeID).sorted()
            guard !extras.isEmpty else { return .failure(.planInvalid(problem)) }
            var anchored = rects.filter { boundIDs.contains($0.key) }
            for id in extras {
                let rightmost = anchored.values.max { $0.maxX < $1.maxX }
                let size = finalSize[id] ?? .zero
                let origin = CGPoint(x: rightmost?.maxX ?? 0, y: rightmost?.minY ?? 0)
                let rect = CGRect(origin: origin, size: size)
                anchored[id] = rect
                origins[id] = origin
                parked.append(id)
            }
            rects = anchored
            if let stillBad = Arrangement.validate(rects) { return .failure(.planInvalid(stillBad)) }
        }

        let originSteps = active.map { display in
            OriginStep(
                runtimeID: display.runtimeID,
                slot: present.first { $0.1.runtimeID == display.runtimeID }?.0.slot,
                from: display.bounds.origin,
                to: origins[display.runtimeID] ?? display.bounds.origin)
        }.sorted { $0.runtimeID < $1.runtimeID }

        // Постоянная запись — только когда всё однозначно.
        let resolutions = IdentityResolver.resolve(snapshot: snapshot, assignments: assignments, overrides: overrides)
        let confident = present.allSatisfy { _, display in
            resolutions.first { $0.runtimeID == display.runtimeID }?.confidence == .high
        }
        let option: ApplyOption = (missing.isEmpty && confident && modeSteps.allSatisfy { !$0.substituted } && parked.isEmpty)
            ? .permanently : .forSession

        return .success(ApplyPlan(
            profileID: profile.id, fingerprint: profile.fingerprint,
            modeSteps: modeSteps.sorted { $0.runtimeID < $1.runtimeID },
            originSteps: originSteps, parkedExtras: parked, option: option, isComplete: missing.isEmpty, mirrorSteps: mirrorSteps))
    }

    /// Перестраивает расстановку от главного экрана по соседству из профиля. nil — профиль не связный или нет главного.
    static func relayout(
        present: [(SlotLayout, ObservedDisplay)],
        finalSize: [UInt32: CGSize]
    ) -> [UInt32: CGPoint]? {
        var oldRect: [UInt32: CGRect] = [:]
        for (layout, display) in present {
            oldRect[display.runtimeID] = CGRect(
                origin: layout.origin, size: CGSize(width: layout.mode.width, height: layout.mode.height))
        }
        let rootEntry = present.first { $0.0.isMain } ?? present.first { $0.0.origin == .zero }
        guard let root = rootEntry?.1.runtimeID, let rootOld = oldRect[root], let rootSize = finalSize[root] else { return nil }
        var newRect: [UInt32: CGRect] = [root: CGRect(origin: rootOld.origin, size: rootSize)]
        var queue = [root]
        while !queue.isEmpty {
            let parent = queue.removeFirst()
            guard let parentOld = oldRect[parent], let parentNew = newRect[parent] else { continue }
            for (_, display) in present where newRect[display.runtimeID] == nil {
                guard let childOld = oldRect[display.runtimeID], let size = finalSize[display.runtimeID],
                      Arrangement.touch(parentOld, childOld) else { continue }
                let origin: CGPoint
                if childOld.minX == parentOld.maxX {
                    origin = CGPoint(x: parentNew.maxX, y: parentNew.minY + (childOld.minY - parentOld.minY))
                } else if childOld.maxX == parentOld.minX {
                    origin = CGPoint(x: parentNew.minX - size.width, y: parentNew.minY + (childOld.minY - parentOld.minY))
                } else if childOld.minY == parentOld.maxY {
                    origin = CGPoint(x: parentNew.minX + (childOld.minX - parentOld.minX), y: parentNew.maxY)
                } else {
                    origin = CGPoint(x: parentNew.minX + (childOld.minX - parentOld.minX), y: parentNew.minY - size.height)
                }
                newRect[display.runtimeID] = CGRect(origin: origin, size: size)
                queue.append(display.runtimeID)
            }
        }
        guard newRect.count == present.count else { return nil }
        return newRect.mapValues(\.origin)
    }

    /// Режим с тем же размером в точках и пикселях и частотой ±0,5 Гц; иначе ближайший по логическому размеру
    /// (с пометкой «замена»); иначе nil.
    static func pickMode(wanted: ModeSpec, from available: [ModeSpec]) -> (ModeSpec, substituted: Bool)? {
        // 59,94 и 60 Гц оба «близки» к 60: берётся ближайший по частоте, а не первый в каталоге (выбор владельца — точный режим).
        let close = available.filter { wanted.isClose(to: $0) }
        let exact = wanted.hz > 0 ? close.min { abs($0.hz - wanted.hz) < abs($1.hz - wanted.hz) } : close.first
        if let exact { return (exact, false) }
        // Тот же размер в точках у другого вида (чёткий ↔ нечёткий): расстановка не меняется — это лучшая замена (DisplayLink на Apple
        // Mx теряет часть чётких режимов). Частота — ближайшая.
        let samePoints = available.filter { $0.width == wanted.width && $0.height == wanted.height }
        if let other = wanted.hz > 0 ? samePoints.min(by: { abs($0.hz - wanted.hz) < abs($1.hz - wanted.hz) }) : samePoints.first {
            return (other, true)
        }
        let sameKind = available.filter { $0.isHiDPI == wanted.isHiDPI }
        let nearest = sameKind.min {
            abs($0.width - wanted.width) + abs($0.height - wanted.height) < abs($1.width - wanted.width) + abs($1.height - wanted.height)
        }
        guard let nearest else { return nil }
        // Замена, непохожая на нужное больше чем на четверть, — не замена, а другая раскладка.
        let tooFar = abs(nearest.width - wanted.width) * 4 > wanted.width || abs(nearest.height - wanted.height) * 4 > wanted.height
        return tooFar ? nil : (nearest, true)
    }
}

/// Настоящее применение: одна транзакция CoreGraphics по плану. Сам по себе не знает про CoreGraphics — работает через
/// `DisplayConfigAPI`, поэтому порядок вызовов и обработка ошибок проверяются подставным API без экрана.
public struct DisplayLayoutApplier: LayoutApplier {
    private let api: any DisplayConfigAPI

    public init(api: any DisplayConfigAPI) {
        self.api = api
    }

    public func commit(_ plan: ApplyPlan) async -> Result<Void, ApplyFailure> {
        guard let transaction = api.begin() else { return .failure(.cg(step: "begin", code: -1)) }
        // Порядок: видеоповторы → режимы → положения → фиксация. Повтор первым: экран, ставший повтором, в расстановке уже не участник.
        for step in plan.mirrorSteps {
            let code = transaction.setMirror(runtimeID: step.runtimeID, of: step.masterID)
            if code != 0 {
                transaction.cancel()
                return .failure(.cg(step: step.label, code: code))
            }
        }
        for step in plan.modeSteps {
            let code = transaction.setMode(runtimeID: step.runtimeID, mode: step.to)
            if code != 0 {
                transaction.cancel()
                // «Такого режима у экрана нет» (каталог сменился между планом и записью) — наш отказ, а не отказ системы.
                if code == DisplayConfigCodes.modeNotFound { return .failure(.modeUnavailable(slot: step.slot, wanted: step.to)) }
                return .failure(.cg(step: "mode:\(step.slot.rawValue)", code: code))
            }
        }
        for step in plan.originSteps {
            let code = transaction.setOrigin(runtimeID: step.runtimeID, x: Int32(step.to.x.rounded()), y: Int32(step.to.y.rounded()))
            if code != 0 {
                transaction.cancel()
                return .failure(.cg(step: "origin:\(step.slot?.rawValue ?? "#\(step.runtimeID)")", code: code))
            }
        }
        let code = transaction.complete(option: plan.option)
        if code != 0 {
            transaction.cancel()
            return .failure(.cg(step: "complete", code: code))
        }
        return .success(())
    }
}

/// Коды отказа самой программы (не CoreGraphics) у `DisplayConfigTransaction`: отрицательные, у CoreGraphics таких нет.
public enum DisplayConfigCodes {
    /// Транзакции нет: уже завершена или отменена.
    public static let noTransaction: Int32 = -1
    /// У экрана нет нужного режима: каталог сменился между планом и записью.
    public static let modeNotFound: Int32 = -2
}

/// Одна открытая транзакция настройки экранов. Живёт только внутри одного `commit` (без `await`), поэтому не `Sendable`.
public protocol DisplayConfigTransaction: AnyObject {
    /// Возвращают код CoreGraphics (0 — успех).
    func setOrigin(runtimeID: UInt32, x: Int32, y: Int32) -> Int32
    func setMode(runtimeID: UInt32, mode: ModeSpec) -> Int32
    /// Сделать экран `runtimeID` видеоповтором экрана `masterID`; nil — снять повтор.
    func setMirror(runtimeID: UInt32, of masterID: UInt32?) -> Int32
    func complete(option: ApplyOption) -> Int32
    func cancel()
}

public protocol DisplayConfigAPI: Sendable {
    /// Начинает транзакцию; nil — система отказала.
    func begin() -> (any DisplayConfigTransaction)?
}
