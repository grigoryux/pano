import Foundation
import MonitorDesign

// ═══════════════════════════════════════════════════════════════════════════════
// Что крупно сказано наверху страницы и панели из строки меню — всегда одно: вопрос системы («Нужен доступ к окнам», «Ждём TriFold-R ·
// 7 с»), предложение взять профили прежних мониторов или что с выбранным профилем («Всё на месте»). Старшинство — в этом порядке; вопрос
// системы один (`StatusPresenter.topic`), а предложение уступает мониторам: пока они стоят не так или PANO их возвращает, крупно об этом.
// Синяя кнопка тоже одна: у вопроса с кнопкой — его, иначе «Вернуть» или «Запомнить», если они поправят состояние. Чистая функция:
// проверяется без окна.
//
// В панели слова те же, а отличий три (`HeadlinePlace.panel`): имени профиля в подписи нет — выбранный отмечен капсулой ниже; профилей нет —
// запоминает «Запомнить», она и синяя (карточки «Новый профиль» в панели нет); ответ «Повторить» или «Запомнить заново» — не отдельная
// кнопка, а синяя «Вернуть» или «Запомнить» тут же под макетом.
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
    /// Сказано про возврат: рядом хватает слова «Отменить».
    public var tellsReturn = false

    public static func make(
        banner: SystemBanner?, offer: CarryOverPrompt?, line: ProfileStatusLine, place: HeadlinePlace = .page
    ) -> DeskHeadline {
        let page = onPage(banner: banner, offer: offer, line: line)
        return place == .panel ? page.inPanel(line) : page
    }

    private func inPanel(_ line: ProfileStatusLine) -> DeskHeadline {
        var shown = self
        if kind == .profile {
            shown.detail = line.note
            if line == .noProfiles { shown.main = .remember }
        }
        if let primary, primary.isCoveredByMainButtons {
            shown.primary = nil
            shown.main = primary.command == .restore || primary.command == .applyLayout ? .restore : .remember
        }
        return shown
    }

    private static func onPage(banner: SystemBanner?, offer: CarryOverPrompt?, line: ProfileStatusLine) -> DeskHeadline {
        if let banner {
            return DeskHeadline(
                kind: .question, title: banner.title, detail: banner.subtitle, symbol: banner.symbol, tone: banner.tone,
                primary: banner.primary, secondary: banner.secondary, main: banner.primary == nil ? line.main : nil)
        }
        if let offer, line == .noProfiles {
            return DeskHeadline(
                kind: .offer, title: offer.title, detail: offer.subtitle, symbol: PanoIcon.profiles, tone: .progress, primary: offer.take,
                secondary: offer.decline)
        }
        return DeskHeadline(
            kind: .profile, title: line.title, detail: line.detail, symbol: line.symbol, tone: line.tone, main: line.main,
            explainsRings: line.explainsRings, tellsReturn: line.tellsReturn)
    }
}
