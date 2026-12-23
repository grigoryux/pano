import MonitorCore
import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Снимок стола улетает в карточку профиля — когда «Запомнить» сработало: видно, что запомнено (весь стол) и куда (в этот профиль).
//
// Летит копия макета: те же корпуса, обои и окна. Она начинает ровно поверх макета и ложится ровно на картинку в карточке — корпусами на
// корпуса, — поэтому ни в начале, ни в конце ничего не прыгает. Пока она в пути, на карточке ещё прежняя картинка; легла — картинка под ней
// становится новой, и копия растворяется. Откуда и куда лететь, вид узнаёт по «якорям» макета и карточек, сама копия рисуется поверх
// страницы. При «Уменьшить движение» снимок не летит.
// ═══════════════════════════════════════════════════════════════════════════════

/// Путь снимка в точках страницы. Чистое значение: тест проверяет, что копия начинает на макете и садится на корпуса карточки.
struct FlightRoute: Equatable {
    /// Рамка корпусов мониторов на макете и рамка тех же корпусов в карточке.
    var start: CGRect
    var end: CGRect

    /// - Parameters:
    ///   - stage, stageOrigin: раскладка макета и где он на странице.
    ///   - card, cardOrigin: раскладка картинки в карточке и где она.
    /// Мониторы макета и карточки могут отличаться (отключённого на макете уже нет) — сверяются общие; общих нет — лететь некуда (`nil`).
    init?(stage: StageLayout, at stageOrigin: CGPoint, card: StageLayout, at cardOrigin: CGPoint) {
        let common = Set(stage.devices.map(\.id)).intersection(card.devices.map(\.id))
        let start = Self.bodies(stage, common)
        let end = Self.bodies(card, common)
        guard start.width > 1, end.width > 1 else { return nil }
        self.start = start.offsetBy(dx: stageOrigin.x, dy: stageOrigin.y)
        self.end = end.offsetBy(dx: cardOrigin.x, dy: cardOrigin.y)
    }

    private static func bodies(_ layout: StageLayout, _ slots: Set<SlotID>) -> CGRect {
        layout.devices.filter { slots.contains($0.id) }.reduce(CGRect.null) { $0.union($1.geometry.body) }
    }

    /// Во сколько раз копия меньше макета на этой доле пути (0…1): каждую долю — в одинаковое число раз, глазу это ровное удаление.
    func scale(at progress: CGFloat) -> CGFloat {
        pow(end.width / start.width, progress)
    }

    /// Центр корпусов на этой доле пути: дуга — сначала вверх, потом к карточке.
    func center(at progress: CGFloat) -> CGPoint {
        let (a, b) = (CGPoint(x: start.midX, y: start.midY), CGPoint(x: end.midX, y: end.midY))
        let bend = CGPoint(x: a.x + (b.x - a.x) * 0.3, y: b.y + (a.y - b.y) * 0.2)
        let rest = 1 - progress
        return CGPoint(
            x: rest * rest * a.x + 2 * rest * progress * bend.x + progress * progress * b.x,
            y: rest * rest * a.y + 2 * rest * progress * bend.y + progress * progress * b.y)
    }
}

// MARK: - Якоря

/// Где на странице макет и картинки карточек и что на них нарисовано.
struct FlightAnchors {
    struct Spot {
        var bounds: Anchor<CGRect>
        var picture: ProfilePicture
    }

    var stage: Spot?
    /// По номеру профиля.
    var cards: [String: Spot] = [:]
}

struct FlightAnchorsKey: PreferenceKey {
    static var defaultValue: FlightAnchors { FlightAnchors() }

    static func reduce(value: inout FlightAnchors, nextValue: () -> FlightAnchors) {
        let next = nextValue()
        value.stage = next.stage ?? value.stage
        value.cards.merge(next.cards) { _, new in new }
    }
}

extension View {
    /// Отсюда снимок стола улетает.
    func flightStart(_ picture: ProfilePicture, isOn: Bool) -> some View {
        anchorPreference(key: FlightAnchorsKey.self, value: .bounds) {
            isOn ? FlightAnchors(stage: FlightAnchors.Spot(bounds: $0, picture: picture)) : FlightAnchors()
        }
    }

    /// Сюда садится снимок, запомненный в профиль `id`.
    func flightEnd(_ id: String, _ picture: ProfilePicture) -> some View {
        anchorPreference(key: FlightAnchorsKey.self, value: .bounds) {
            FlightAnchors(cards: [id: FlightAnchors.Spot(bounds: $0, picture: picture)])
        }
    }

    /// Страница, поверх которой летит снимок (`AppModel.snapshotFlight`).
    func snapshotFlightHost(model: AppModel) -> some View {
        modifier(SnapshotFlightHost(model: model))
    }
}

// MARK: - Полёт

private struct SnapshotFlightHost: ViewModifier {
    let model: AppModel

    /// Лететь оказалось некуда (карточки или макета на странице нет) — не ждать вечно: пока снимок «в пути», на карточке прежняя картинка.
    private static let patience: Duration = .seconds(3)

    func body(content: Content) -> some View {
        content
            .overlayPreferenceValue(FlightAnchorsKey.self) { anchors in
                if let flight = model.snapshotFlight, let stage = anchors.stage, let card = anchors.cards[flight.profileID] {
                    GeometryReader { proxy in
                        let frame = proxy[stage.bounds]
                        if let route = FlightRoute(
                            stage: stage.picture.layout, at: frame.origin, card: card.picture.layout, at: proxy[card.bounds].origin) {
                            FlyingSnapshot(picture: stage.picture, frame: frame, route: route, model: model, flight: flight)
                                .id(flight.id)
                        }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .task(id: model.snapshotFlight?.id) {
                guard let id = model.snapshotFlight?.id else { return }
                do { try await Task.sleep(for: Self.patience) } catch { return }
                model.snapshotGone(id)
            }
    }
}

private struct FlyingSnapshot: View {
    let picture: ProfilePicture
    /// Место макета на странице.
    let frame: CGRect
    let route: FlightRoute
    let model: AppModel
    let flight: SnapshotFlight

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0
    @State private var dissolved = false

    var body: some View {
        SnapshotInFlight(
            progress: progress, picture: picture, frame: frame, route: route, icons: model.icons, wallpapers: model.wallpapers,
            dimming: model.settings.dimming)
            .opacity(reduceMotion || dissolved ? 0 : 1)
            .onAppear {
                guard !reduceMotion else { return model.snapshotGone(flight.id) }
                withAnimation(Motion.flight) {
                    progress = 1
                } completion: {
                    model.snapshotLanded(flight.id)
                    // Картинка карточки сменяется под снимком; сменилась — он больше не нужен.
                    withAnimation(Motion.hover.delay(0.3)) {
                        dissolved = true
                    } completion: {
                        model.snapshotGone(flight.id)
                    }
                }
            }
    }
}

/// Копия макета на доле пути `progress`: рисуется в размер макета и уменьшается целиком — окна в ней не перерисовываются на лету. Короткая
/// тень отделяет её от страницы.
struct SnapshotInFlight: View {
    let progress: CGFloat
    let picture: ProfilePicture
    let frame: CGRect
    let route: FlightRoute
    let icons: any AppIconProviding
    let wallpapers: any WallpaperProviding
    /// Экраны снимка такие же тёмные, как на макете, с которого он снят.
    var dimming: [String: Int] = [:]

    var body: some View {
        ProfileThumbnail(picture: picture, icons: icons, wallpapers: wallpapers, dimming: dimming)
            .compositingGroup()
            .shadow(color: .black.opacity(0.35), radius: 5, y: 3)
            .modifier(InFlight(progress: progress, frame: frame, route: route))
    }
}

private struct InFlight: ViewModifier, Animatable {
    var progress: CGFloat
    let frame: CGRect
    let route: FlightRoute

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let center = route.center(at: progress)
        content
            .scaleEffect(
                route.scale(at: progress),
                anchor: UnitPoint(x: (route.start.midX - frame.minX) / max(frame.width, 1), y: (route.start.midY - frame.minY) / max(frame.height, 1)))
            .position(x: frame.midX + center.x - route.start.midX, y: frame.midY + center.y - route.start.midY)
    }
}
