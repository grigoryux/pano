import Foundation
import Testing
@testable import MonitorFeatures

@Suite("Русские формы слов и времени")
struct RussianTextTests {
    @Test("Форма слова по числу: 1, 2–4, 5–20, 21, 22, 25, 101, 111, 112",
          arguments: [
              (0, "экранов"), (1, "экран"), (2, "экрана"), (3, "экрана"), (4, "экрана"), (5, "экранов"), (10, "экранов"),
              (11, "экранов"), (12, "экранов"), (14, "экранов"), (21, "экран"), (22, "экрана"), (25, "экранов"),
              (101, "экран"), (111, "экранов"), (112, "экранов"), (121, "экран"),
          ])
    func pluralForms(_ number: Int, _ expected: String) {
        #expect(RussianText.plural(number, one: "экран", few: "экрана", many: "экранов") == expected)
    }

    @Test("Экраны и окна пишутся с числом")
    func countedWords() {
        #expect(RussianText.screens(4) == "4 экрана")
        #expect(RussianText.screens(1) == "1 экран")
        #expect(RussianText.windows(9) == "9 окон")
        #expect(RussianText.windows(2) == "2 окна")
        #expect(RussianText.windows(21) == "21 окно")
        #expect(RussianText.outOf(3, 4) == "3 из 4")
    }

    @Test("Сколько прошло: секунды, минуты, часы")
    func elapsed() {
        #expect(RussianText.elapsed(-5) == "0 с", "отрицательное считается нулём")
        #expect(RussianText.elapsed(0) == "0 с")
        #expect(RussianText.elapsed(7) == "7 с")
        #expect(RussianText.elapsed(59) == "59 с")
        #expect(RussianText.elapsed(60) == "1 мин")
        #expect(RussianText.elapsed(65) == "1 мин 5 с")
        #expect(RussianText.elapsed(3600) == "1 ч")
        #expect(RussianText.elapsed(3725) == "1 ч 2 мин")
    }

    @Test("Давность: только что, минуты, часы; больше суток — без короткой формы")
    func ago() {
        #expect(RussianText.ago(-3) == "только что")
        #expect(RussianText.ago(59) == "только что")
        #expect(RussianText.ago(60) == "1 мин назад")
        #expect(RussianText.ago(5 * 60 + 20) == "5 мин назад")
        #expect(RussianText.ago(2 * 3600 + 10) == "2 ч назад")
        #expect(RussianText.ago(86_400) == nil)
    }

    @Test("Число со знаком пишется настоящим минусом")
    func signed() {
        #expect(RussianText.signed(-2048) == "−2048")
        #expect(RussianText.signed(0) == "0")
        #expect(RussianText.signed(2056) == "2056")
    }

    @Test("Время и день в заданном часовом поясе: сегодня, вчера, дата")
    func clockAndDay() {
        let zone = MonitorFixtures.timeZone
        let now = MonitorFixtures.referenceNow
        #expect(RussianText.clock(now, timeZone: zone) == "15:32")
        #expect(RussianText.dayAndClock(now.addingTimeInterval(-120), now: now, timeZone: zone) == "сегодня в 15:30")
        #expect(RussianText.dayAndClock(now.addingTimeInterval(-86_400), now: now, timeZone: zone) == "вчера в 15:32")
        #expect(RussianText.dayAndClock(now.addingTimeInterval(-86_400 * 3), now: now, timeZone: zone) == "16.10 в 15:32")
        #expect(RussianText.when(now.addingTimeInterval(-30), now: now, timeZone: zone) == "только что")
        #expect(RussianText.when(now.addingTimeInterval(-86_400 * 3), now: now, timeZone: zone) == "16.10 в 15:32")
    }
}
