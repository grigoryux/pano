import Foundation
import MonitorCore

// Самопроверка скорости курсора. Отдельным файлом: работа над курсором не пересекается с экранами и окнами.
extension SelfChecks {
    /// `--smoke-pointer`: что программа видит у курсора на настоящем Mac — штатные кривые, узел ввода, выбор ползунков, ступень.
    /// ТОЛЬКО ЧТЕНИЕ: записи скорости здесь нет вовсе (`HIDPointerSystem` вызывается только читающими методами; писать скорость
    /// можно лишь в MonitorMac/Pointer/ — за этим следит scripts/lint.sh). Код 0 — всё читается и ступень из штатных кривых строится;
    /// 75 — штатных кривых нет (нет трекпада или мыши Apple): проверять нечего.
    public static func pointerSpeed() -> Int32 {
        print("--smoke-pointer: курсор на настоящем Mac, только чтение")
        let folder = FileManager.default.temporaryDirectory.appending(path: "monitor-pointer-smoke-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let system = HIDPointerSystem(folder: folder, home: FileManager.default.homeDirectoryForCurrentUser)
        var failures = 0
        func check(_ name: String, _ passed: Bool, _ detail: String = "") {
            print("\(passed ? "ok     " : "ПРОВАЛ ") \(name)\(detail.isEmpty ? "" : " — \(detail)")")
            if !passed { failures += 1 }
        }

        let stock: [PointerAccelerationCurve.Curve]
        do {
            stock = try system.stockCurves()
        } catch {
            print("штатных кривых в реестре нет: трекпада или мыши Apple не видно")
            return skipped
        }
        let index = PointerAccelerationCurve.indexKey
        print("штатных кривых: \(stock.count), верхняя \(Double(stock.last?[index] ?? 0) / 65536)")

        // Ступень строится из штатных кривых ЭТОГО Mac: если macOS сменила их вид, ступень не включится, и это надо увидеть сразу.
        let sample = PointerAccelerationCurve.boosted(stock, multiplier: 1.45)
        let gain = PointerAccelerationCurve.gainKeys[0]
        let grown = sample?.last.flatMap { extra in stock.last?[gain].map { Double(extra[gain] ?? 0) / Double($0) } } ?? 0
        check("ступень строится из штатных кривых", sample != nil && sample?.count == stock.count + 1 && abs(grown - 1.45) < 0.001,
              sample == nil ? "штатные кривые не того вида" : "усиление ×\(String(format: "%.3f", grown))")

        do {
            let snapshot = try system.snapshot()
            let speeds = PointerDevice.allCases.compactMap { device in snapshot.acceleration[device].map { "\(device == .trackpad ? "трекпад" : "мышь") \($0)" } }
            check("узел ввода читается", !snapshot.acceleration.isEmpty, speeds.joined(separator: ", "))
            if snapshot.curves.isEmpty {
                print("ступени в системе нет")
            } else if PointerAccelerationCurve.looksBoosted(snapshot.curves) {
                let live = snapshot.curves.last?[gain].flatMap { value in stock.last?[gain].map { Double(value) / Double($0) } } ?? 0
                print("ступень в системе стоит: ×\(String(format: "%.2f", live)) к максимуму")
            } else {
                // Чужие кривые — не вина этой сборки: сказать, но не краснеть.
                print("в системе чужие кривые скорости (\(snapshot.curves.count)): включить ступень в PANO не получится, пока их держит другая программа")
            }
        } catch {
            check("узел ввода читается", false, "\(error)")
        }

        let prefs = system.preferences()
        let chosen = PointerDevice.allCases.compactMap { device in prefs[device].map { "\(device == .trackpad ? "трекпад" : "мышь") \($0)" } }
        print("ползунки в «Системных настройках»: \(chosen.isEmpty ? "значений нет" : chosen.joined(separator: ", "))")
        print("прежняя фоновая программа: \(system.hasLegacyAgent ? "стоит" : "нет")")
        print(failures == 0 ? "скорость курсора: читается, всё в порядке" : "скорость курсора: провалов \(failures)")
        return failures == 0 ? 0 : 1
    }
}
