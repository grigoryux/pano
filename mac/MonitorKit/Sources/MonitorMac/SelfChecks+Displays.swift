import Foundation
import MonitorCore
import MonitorDisplays

// Самопроверки слоя экранов. Живут отдельным файлом, чтобы работа над экранами и над окнами не пересекалась.
extension SelfChecks {
    /// `--dry-run-plan`: что программа сделала бы с сохранённой раскладкой; любая запись запрещена. Этап M3.
    public static func dryRunPlan() -> Int32 {
        print("--dry-run-plan: ещё не реализовано (этап M3)")
        return skipped
    }

    /// `--smoke-displays`: ТОЛЬКО ЧТЕНИЕ — какие экраны видит программа, их ключи, предложенные места и отпечаток набора.
    /// Код 0 — хотя бы один экран прочитан; 75 — экранов не видно (нет сессии пользователя).
    public static func displays() -> Int32 {
        DisplaysRunLoopBridge.runBlocking { await displaysReport() }
    }

    static func displaysReport() async -> Int32 {
        let snapshot = await LiveDisplayProbe().snapshot()
        guard !snapshot.displays.isEmpty else {
            print("экранов не видно: нет сессии пользователя?")
            return skipped
        }
        let active = snapshot.active
        let proposals = SlotNamer.proposals(for: active)
        let ordinals = Dictionary(uniqueKeysWithValues: zip(active.map(\.runtimeID), IdentityResolver.resolve(displays: active, assignments: []).map(\.ordinal)))
        print("экранов: \(snapshot.displays.count) (активных: \(active.count)), главный: #\(snapshot.mainID.map(String.init) ?? "?")")
        for display in snapshot.displays.sorted(by: { $0.runtimeID < $1.runtimeID }) {
            let b = display.bounds
            let m = display.mode
            let name = display.evidence.isBuiltin ? "встроенный" : (display.evidence.name.isEmpty ? "(имя не пришло)" : display.evidence.name)
            let slot = proposals[display.runtimeID].map { " → место «\($0)» (предложение)" } ?? ""
            print(String(
                format: "  #%-3u %-18@ %@ (%d,%d) %dx%d, режим %dx%d (%dx%d px) %@ Гц, номер блока %u%@",
                display.runtimeID, name as NSString, (display.isActive ? "активен " : "неактивен") as NSString,
                Int(b.origin.x), Int(b.origin.y), Int(b.width), Int(b.height),
                m.width, m.height, m.pixelWidth, m.pixelHeight, (m.hz == 0 ? "?" : String(m.hz)) as NSString,
                display.evidence.unit, slot as NSString))
            print("        ключ: \(display.key)#\(ordinals[display.runtimeID] ?? 0)")
        }
        let fingerprint = DisplaySetFingerprint.make(for: snapshot.displays)
        print("набор активных экранов: токенов \(DisplaySetFingerprint.tokens(for: snapshot.displays).count), отпечаток \(DisplaySetFingerprint.short(fingerprint))")

        // Сохранённые профили — только чтение файла (битый файл здесь НЕ откладывается: это не проверка записи).
        let paths = MonitorPaths.live()
        if let document = LayoutStore.peek(url: paths.layoutsFile) {
            print("профилей на диске: \(document.profiles.count), автоприменение: \(document.autoApply ? "включено" : "выключено")")
            switch ProfileMatcher.match(snapshot: snapshot, document: document) {
            case .complete(let profile):
                let diff = DisplayDiff.compare(snapshot: snapshot, profile: profile)
                print("подходит профиль «\(profile.name)»: разница \(diff.isEmpty ? "пуста" : "есть (\(diff.entries.count) экр., нет на месте: \(diff.missing.count))")")
            case .partial(let partial):
                print("профиль «\(partial.profile.name)» подходит не полностью: нет \(partial.missing.map(\.name).joined(separator: ", "))")
            case .unknown:
                print("ни один профиль не подходит к этому набору")
            }
        } else {
            print("профилей на диске: нет (или файл не читается)")
        }
        return 0
    }
}
