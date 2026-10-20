import CoreGraphics
import Foundation
import MonitorCore

/// Где окно стояло: на каком экране (по месту, а не по номеру системы), в точках от начала экрана и в долях экрана.
/// Размер экрана хранится, чтобы при возвращении понять, годятся ли точки: тот же размер — точки, иной — доли.
public struct Placement: Codable, Sendable, Equatable {
    public var slot: SlotID
    /// Прямоугольник окна в точках от левого верхнего угла экрана.
    public var rel: CGRect
    /// То же в долях размера экрана (0…1; у окон, вылезающих за край, бывает меньше нуля или больше единицы).
    public var frac: CGRect
    public var displaySize: CGSize

    public init(slot: SlotID, rel: CGRect, frac: CGRect, displaySize: CGSize) {
        self.slot = slot
        self.rel = rel
        self.frac = frac
        self.displaySize = displaySize
    }

    /// Место окна `frame` на экране слота `slot` с границами `displayBounds` (общие координаты CG).
    public init(frame: CGRect, slot: SlotID, displayBounds: CGRect) {
        let rel = CGRect(x: frame.minX - displayBounds.minX, y: frame.minY - displayBounds.minY, width: frame.width, height: frame.height)
        let width = displayBounds.width
        let height = displayBounds.height
        let frac: CGRect
        if width > 0, height > 0 {
            frac = CGRect(x: rel.minX / width, y: rel.minY / height, width: rel.width / width, height: rel.height / height)
        } else {
            frac = .zero
        }
        self.init(slot: slot, rel: rel, frac: frac, displaySize: displayBounds.size)
    }

    /// Допуск на «тот же размер экрана»: целые точки округляются системой по-разному.
    public static let sameSizeTolerance: CGFloat = 1

    /// Куда поставить окно на экране с границами `displayBounds`: тот же размер экрана — в точках, иной — по долям.
    public func target(onDisplay displayBounds: CGRect) -> CGRect {
        let sameSize = abs(displayBounds.width - displaySize.width) <= Self.sameSizeTolerance
            && abs(displayBounds.height - displaySize.height) <= Self.sameSizeTolerance
        if sameSize {
            return CGRect(x: displayBounds.minX + rel.minX, y: displayBounds.minY + rel.minY, width: rel.width, height: rel.height)
        }
        return CGRect(
            x: displayBounds.minX + frac.minX * displayBounds.width,
            y: displayBounds.minY + frac.minY * displayBounds.height,
            width: frac.width * displayBounds.width,
            height: frac.height * displayBounds.height
        )
    }
}

/// Запись об одном окне в профиле. Заголовок хранится только в файле владельца и нужен для опознания окна;
/// в журнал он не попадает никогда.
public struct WindowRecord: Codable, Sendable, Equatable, Identifiable {
    /// Устойчивый номер записи: на него ссылаются журнал отмены, очередь отложенных и счётчики попыток.
    public var id: UUID
    public var bundleID: String
    public var title: String
    /// Заголовок этого окна меняется сам (чат, вкладка): при сопоставлении он не учитывается.
    public var titleVolatile: Bool
    /// Документ окна (`AXDocument`), если он есть: совпадение документа решает сопоставление.
    public var docURL: String?
    /// Порядковый номер среди окон этого приложения в порядке, в каком их отдаёт Accessibility.
    public var ordinal: Int
    public var isMinimized: Bool
    public var isFullScreen: Bool
    public var placement: Placement
    /// Когда окно видели в последний раз (для вытеснения давно пропавших записей).
    public var lastSeen: Date
    /// Рабочий стол окна (ключ стола, uuid); `nil` — неизвестен (старая запись, стол не определился, окно на всех столах). Пишется
    /// только по надёжным столам опроса (точный источник, столы не менялись); хранится только в файле окон.
    public var desktopID: String?

    public init(
        id: UUID = UUID(),
        bundleID: String,
        title: String,
        titleVolatile: Bool = false,
        docURL: String? = nil,
        ordinal: Int,
        isMinimized: Bool = false,
        isFullScreen: Bool = false,
        placement: Placement,
        lastSeen: Date = Date(timeIntervalSince1970: 0),
        desktopID: String? = nil
    ) {
        self.id = id
        self.bundleID = bundleID
        self.title = title
        self.titleVolatile = titleVolatile
        self.docURL = docURL
        self.ordinal = ordinal
        self.isMinimized = isMinimized
        self.isFullScreen = isFullScreen
        self.placement = placement
        self.lastSeen = lastSeen
        self.desktopID = desktopID
    }

    private enum CodingKeys: String, CodingKey {
        case id, bundleID, title, titleVolatile, docURL, ordinal, isMinimized, isFullScreen, placement, lastSeen, desktopID
    }

    /// Необязательные поля читаются с запасными значениями: файл, записанный более поздней сборкой той же
    /// схемы, не должен ломаться из-за добавленного или отсутствующего поля.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        bundleID = try container.decode(String.self, forKey: .bundleID)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        titleVolatile = try container.decodeIfPresent(Bool.self, forKey: .titleVolatile) ?? false
        docURL = try container.decodeIfPresent(String.self, forKey: .docURL)
        ordinal = try container.decodeIfPresent(Int.self, forKey: .ordinal) ?? 0
        isMinimized = try container.decodeIfPresent(Bool.self, forKey: .isMinimized) ?? false
        isFullScreen = try container.decodeIfPresent(Bool.self, forKey: .isFullScreen) ?? false
        placement = try container.decode(Placement.self, forKey: .placement)
        lastSeen = try container.decodeIfPresent(Date.self, forKey: .lastSeen) ?? Date(timeIntervalSince1970: 0)
        desktopID = try container.decodeIfPresent(String.self, forKey: .desktopID)  // старые файлы стола не знают
    }
}
