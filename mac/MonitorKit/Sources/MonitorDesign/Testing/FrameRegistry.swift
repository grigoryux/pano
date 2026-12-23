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
    /// Чей вид записал рамку последним: у одного имени бывает две копии (`ViewThatFits` держит оба варианта строки), и исчезнувшая
    /// копия не должна стирать рамку той, что осталась.
    private var owners: [String: UUID] = [:]

    public init() {}

    public func set(_ frame: CGRect, for id: String, owner: UUID? = nil) {
        frames[id] = frame
        if let owner { owners[id] = owner }
    }

    /// Вид исчез: его рамки больше нет (иначе тест нажимал бы туда, где кнопки уже нет). Стирается, только если рамку записал он сам.
    public func remove(_ id: String, owner: UUID) {
        guard owners[id] == owner else { return }
        frames[id] = nil
        owners[id] = nil
    }

    public func frame(_ id: String) -> CGRect? {
        frames[id]
    }

    public var ids: [String] { frames.keys.sorted() }
}

public extension EnvironmentValues {
    @Entry var frameRegistry: FrameRegistry?
}

/// Последняя рамка, которую записал сам вид (без перерисовки при записи).
@MainActor
private final class LastFrame {
    var value: CGRect?
}

private struct RegisteredFrame: ViewModifier {
    let id: String
    @Environment(\.frameRegistry) private var registry
    @State private var owner = UUID()
    @State private var last = LastFrame()

    func body(content: Content) -> some View {
        if let registry {
            content.onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                last.value = frame
                registry.set(frame, for: id, owner: owner)
            }
            .onAppear {
                // Вид вернулся (тот же вариант строки снова выбран): главная — ЕГО последняя рамка, а не та, что записала другая копия.
                if let frame = last.value { registry.set(frame, for: id, owner: owner) }
            }
            .onDisappear { registry.remove(id, owner: owner) }
            // Тот же вид стал другим элементом (крупная строка: был вопрос системы, стало состояние профиля): под прежним именем его нет.
            .onChange(of: id) { old, new in
                registry.remove(old, owner: owner)
                if let frame = last.value { registry.set(frame, for: new, owner: owner) }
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
