import AppKit
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Стекло окна — как у DeskOS: под окном размытие того, что за ним (системный материал «под окном»), сверху подложка окна,
// плотность которой владелец выбирает ползунком «Стекло окна» (0 — сплошная, 1 — самое прозрачное). Окно прозрачное
// (`isOpaque = false`, фон `.clear`), иначе своя подложка окна закрыла бы стекло. Стекло доходит до самого верха: полоса
// инструментов без своей подложки, светофор и значки лежат прямо на стекле.
//
// Почему не `.glassEffect` на всё окно: тогда системное стекло шапки и правой панели легло бы стеклом на стекло (стекло не
// «видит» другое стекло), плотность не регулировалась бы, а на листах состояний оно пропадает целиком.
// Только в живом окне: на листе — `StaticWindowGlass` (имитация по той же формуле).
// ═══════════════════════════════════════════════════════════════════════════════

struct WindowGlass: View {
    let amount: Double
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            BehindWindowBlur()
            Color(nsColor: .windowBackgroundColor)
                .opacity(WindowGlassRule.overlayOpacity(amount: amount, reduceTransparency: reduceTransparency))
        }
        .background(ClearWindowBackground())
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Размытие того, что под окном (как у системных боковых панелей и виджетов).
private struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .underWindowBackground
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// Делает окно прозрачным, когда вид оказывается в нём: иначе сплошная подложка окна закрыла бы стекло.
private struct ClearWindowBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ClearingView() }
    func updateNSView(_ view: NSView, context: Context) {}

    final class ClearingView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.isOpaque = false
            window.backgroundColor = .clear
        }
    }
}
