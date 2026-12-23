import Foundation
import MonitorDesign

// ═══════════════════════════════════════════════════════════════════════════════
// Что крупно сказано наверху страницы — всегда одно: вопрос системы («Нужен доступ к окнам», «Ждём TriFold-R · 7 с»), предложение взять
// профили прежних мониторов или что с выбранным профилем («Всё на месте»). Старшинство — в этом порядке; вопрос системы один
// (`StatusPresenter.topic`). Синяя кнопка на странице тоже одна: у вопроса с кнопкой — его, иначе «Вернуть» или «Запомнить», если они
// поправят состояние. Чистая функция: проверяется без окна.
// ═══════════════════════════════════════════════════════════════════════════════

public struct DeskHeadline: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// Вопрос системы: что-то нужно от человека или от мониторов.
        case question
        /// Взять профили прежних мониторов.
        case offer
        /// Что с выбранным профилем (или что профилей нет).
        case profile
    }

    public var kind: Kind
    public var title: String
    public var detail: String?
    /// Значок (SF Symbols) и его цвет по смыслу.
    public var symbol: String
    public var tone: StatusTone
    /// Главный ответ на вопрос — синей кнопкой под текстом; второй — тихой ссылкой рядом.
    public var primary: StatusCallToAction?
    public var secondary: StatusCallToAction?
    /// Какая из кнопок справа («Запомнить», «Вернуть») синяя; `nil` — ни одна.
    public var main: ProfileStatusLine.Main?
    /// Сказано, что окна не на месте: оранжевые кольца на макете подписи уже не требуют.
    public var explainsRings = false

    public static func make(banner: SystemBanner?, offer: CarryOverPrompt?, line: ProfileStatusLine) -> DeskHeadline {
        if let banner {
            return DeskHeadline(
                kind: .question, title: banner.title, detail: banner.subtitle, symbol: banner.symbol, tone: banner.tone,
                primary: banner.primary, secondary: banner.secondary, main: banner.primary == nil ? line.main : nil)
        }
        if let offer {
            return DeskHeadline(
                kind: .offer, title: offer.title, detail: offer.subtitle, symbol: PanoIcon.profiles, tone: .progress, primary: offer.take,
                secondary: offer.decline)
        }
        return DeskHeadline(
            kind: .profile, title: line.title, detail: line.detail, symbol: line.symbol, tone: line.tone, main: line.main,
            explainsRings: line.explainsRings)
    }
}
