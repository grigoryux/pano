import Foundation
import Testing
@testable import MonitorFeatures

@Suite("Русские формы слов и времени")
struct RussianTextTests {
    @Test("Форма слова по числу: 1, 2–4, 5–20, 21, 22, 25, 101, 111, 112",
          arguments: [
              (0, "мониторов"), (1, "монитор"), (2, "монитора"), (3, "монитора"), (4, "монитора"), (5, "мониторов"), (10, "мониторов"),
              (11, "мониторов"), (12, "мониторов"), (14, "мониторов"), (21, "монитор"), (22, "монитора"), (25, "мониторов"),
              (101, "монитор"), (111, "мониторов"), (112, "мониторов"), (121, "монитор"),
          ])
    func pluralForms(_ number: Int, _ expected: String) {
        #expect(RussianText.plural(number, one: "монитор", few: "монитора", many: "мониторов") == expected)
    }

    @Test("Мониторы и окна пишутся с числом; устройство — «монитор», не «экран»")
    func countedWords() {
        #expect(RussianText.monitors(4) == "4 монитора")
        #expect(RussianText.monitors(1) == "1 монитор")
        #expect(RussianText.monitors(5) == "5 мониторов")
        #expect(RussianText.monitors(21) == "21 монитор")
        #expect(RussianText.windows(9) == "9 окон")
        #expect(RussianText.windows(2) == "2 окна")
        #expect(RussianText.windows(21) == "21 окно")
        #expect(RussianText.outOf(3, 4) == "3 из 4")
    }

    @Test("«1 окно ждёт», «4 окна ждут», «5 окон ждут», «21 окно ждёт»; профили числом и именами в кавычках")
    func waitingAndArrangements() {
        #expect(RussianText.windowsWaiting(1) == "1 окно ждёт")
        #expect(RussianText.windowsWaiting(4) == "4 окна ждут")
        #expect(RussianText.windowsWaiting(5) == "5 окон ждут")
        #expect(RussianText.windowsWaiting(11) == "11 окон ждут")
        #expect(RussianText.windowsWaiting(21) == "21 окно ждёт")
        #expect(RussianText.profiles(1) == "1 профиль" && RussianText.profiles(2) == "2 профиля")
        #expect(RussianText.profiles(5) == "5 профилей" && RussianText.profiles(21) == "21 профиль" && RussianText.profiles(12) == "12 профилей")
        #expect(RussianText.quotedNames([]) == "")
        #expect(RussianText.quotedNames(["Первая"]) == "«Первая»")
        #expect(RussianText.quotedNames(["Первая", "Вторая"]) == "«Первая» и «Вторая»")
        #expect(RussianText.quotedNames(["Первая", "Вторая", "Третья"]) == "«Первая», «Вторая» и «Третья»")
    }

    @Test("«N из M мониторов»: после «из» слово согласуется с общим числом; прежнее имя даёт тот же текст")
    func monitorsOutOf() {
        #expect(RussianText.monitorsOutOf(1, 1) == "1 из 1 монитора")
        #expect(RussianText.monitorsOutOf(2, 2) == "2 из 2 мониторов")
        #expect(RussianText.monitorsOutOf(3, 4) == "3 из 4 мониторов")
        #expect(RussianText.monitorsOutOf(3, 21) == "3 из 21 монитора")
        #expect(RussianText.monitorsOutOf(5, 11) == "5 из 11 мониторов")
        #expect(RussianText.screensOutOf(3, 4) == "3 из 4 мониторов", "подпись под столом берёт прежнее имя — текст новый")
    }

    @Test("Где и чей: «на левой», «у левого монитора», «экрана ноутбука»; монитор с другим именем — в кавычках; номер повтора остаётся")
    func places() {
        #expect(RussianText.onScreen("левая") == "на левой")
        #expect(RussianText.onScreen("ноутбук") == "на ноутбуке")
        #expect(RussianText.onScreen("правая 2") == "на правой 2")
        #expect(RussianText.onScreen("Dell U2723") == "на мониторе «Dell U2723»")
        #expect(RussianText.ofMonitor("левая") == "левого монитора")
        #expect(RussianText.ofMonitor("средняя") == "среднего монитора")
        #expect(RussianText.ofMonitor("правая 2") == "правого монитора 2")
        #expect(RussianText.ofMonitor("ноутбук") == "экрана ноутбука")
        #expect(RussianText.ofMonitor("Dell U2723") == "монитора «Dell U2723»")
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

    @Test("Сколько прошло из предела: «7 с из 45»; предел больше минуты — «1 мин 5 с из 2 мин»; предел пройден или не задан — без «из»")
    func elapsedOfLimit() {
        #expect(RussianText.elapsed(7, of: 45) == "7 с из 45")
        #expect(RussianText.elapsed(45, of: 45) == "45 с из 45")
        #expect(RussianText.elapsed(50, of: 45) == "50 с", "программа ещё ждёт, пока мониторы перестанут мигать: «50 с из 45» выглядело бы ошибкой")
        #expect(RussianText.elapsed(65, of: 120) == "1 мин 5 с из 2 мин")
        #expect(RussianText.elapsed(7, of: 120) == "7 с из 2 мин")
        #expect(RussianText.elapsed(7, of: nil) == "7 с")
        #expect(RussianText.elapsed(-3, of: 45) == "0 с из 45")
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
