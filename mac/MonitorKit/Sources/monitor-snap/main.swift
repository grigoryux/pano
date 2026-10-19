import AppKit
import Foundation
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Листы состояний в PNG — без окон и без экрана владельца.
//
//   swift run --package-path mac/MonitorKit monitor-snap [--out <папка>] [--only <часть имени>]
//
// По умолчанию пишет в `<репозиторий>/.context/design/`. Каждый лист — в светлой и тёмной теме.
// Каркас M0: один лист, чтобы проверить сам конвейер (ImageRenderer → PNG). Листы состояний — в M4.
// ═══════════════════════════════════════════════════════════════════════════════

let arguments = CommandLine.arguments
func argument(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}

// main.swift → monitor-snap → Sources → MonitorKit → mac → корень репозитория
let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let outDir = URL(fileURLWithPath: argument("--out") ?? root.appending(path: ".context/design").path)
let only = argument("--only")
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

struct Sheet {
    let name: String
    let width: CGFloat
    let view: AnyView
}

struct SkeletonSheet: View {
    var body: some View {
        ZStack {
            SnapshotBackdrop()
            VStack(alignment: .leading, spacing: 10) {
                Text("Monitor").font(.system(size: 22, weight: .bold))
                Text("Каркас: конвейер снимков работает").font(Typo.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(Array([Palette.green, Palette.orange, Palette.red, Palette.blue].enumerated()), id: \.offset) { _, tone in
                        Capsule().fill(tone).frame(width: 44, height: 12)
                    }
                }
            }
            .padding(Metrics.panelPadding * 2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

let sheets: [Sheet] = [
    Sheet(name: "skeleton", width: 420, view: AnyView(SkeletonSheet())),
]

var written = 0
var failed = 0
for sheet in sheets where only == nil || sheet.name.contains(only!) {
    for (scheme, suffix) in [(ColorScheme.light, "light"), (ColorScheme.dark, "dark")] {
        guard let output = SnapshotRenderer.render(sheet.view, width: sheet.width, colorScheme: scheme) else {
            print("не нарисовался: \(sheet.name)-\(suffix)")
            failed += 1
            continue
        }
        let file = outDir.appending(path: "\(sheet.name)-\(suffix).png")
        do {
            try output.png.write(to: file)
            written += 1
        } catch {
            print("не записан \(file.path): \(error.localizedDescription)")
            failed += 1
        }
    }
}
print("листов записано: \(written), ошибок: \(failed), папка: \(outDir.path)")
exit(failed == 0 ? 0 : 1)
