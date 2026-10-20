import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Координаты элементов для тестов окна. Дерево доступности у невидимого окна пусто (проверено: без клиента
// доступности SwiftUI его не строит), а нажимать «сеткой наугад», как в DeskOS, медленно и может задеть соседнюю
// кнопку. Поэтому вид может записывать рамку элемента в реестр, который тест кладёт в окружение. В программе
// реестра нет — модификатор ничего не делает.
// ═══════════════════════════════════════════════════════════════════════════════

/// Рамки элементов по их именам, в координатах окна (начало — левый верхний угол содержимого, ось Y вниз).
@MainActor
public final class FrameRegistry {
    public private(set) var frames: [String: CGRect] = [:]

    public init() {}

    public func set(_ frame: CGRect, for id: String) {
        frames[id] = frame
    }

    public func frame(_ id: String) -> CGRect? {
        frames[id]
    }

    public var ids: [String] { frames.keys.sorted() }
}

public extension EnvironmentValues {
    @Entry var frameRegistry: FrameRegistry?
}

private struct RegisteredFrame: ViewModifier {
    let id: String
    @Environment(\.frameRegistry) private var registry

    func body(content: Content) -> some View {
        if let registry {
            content.onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                registry.set(frame, for: id)
            }
        } else {
            content
        }
    }
}

public extension View {
    /// Записать рамку элемента в реестр тестов (если он задан в окружении).
    func registerFrame(_ id: String) -> some View {
        modifier(RegisteredFrame(id: id))
    }
}
