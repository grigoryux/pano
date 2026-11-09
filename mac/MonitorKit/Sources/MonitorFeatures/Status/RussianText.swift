import Foundation
import MonitorCore

// ═══════════════════════════════════════════════════════════════════════════════
// Русские формы слов и коротких величин для строк состояния. Всё чистое: часовой пояс и «сейчас» передаются
// снаружи, поэтому тексты одинаковы в тестах, на листах состояний и в живой программе.
// ═══════════════════════════════════════════════════════════════════════════════

public enum RussianText {
    /// Форма слова по числу: «1 монитор», «2 монитора», «5 мониторов», «11 мониторов», «21 монитор».
    public static func plural<Form>(_ number: Int, one: Form, few: Form, many: Form) -> Form {
        let n10 = abs(number) % 10
        let n100 = abs(number) % 100
        if n10 == 1, n100 != 11 { return one }
        if (2...4).contains(n10), !(12...14).contains(n100) { return few }
        return many
    }

    /// «4 монитора». Устройство для человека — «монитор» (встроенный — «Экран ноутбука»), не «экран» и не «панель».
    public static func monitors(_ number: Int) -> String {
        "\(number) \(plural(number, one: "монитор", few: "монитора", many: "мониторов"))"
    }

    /// «9 окон».
    public static func windows(_ number: Int) -> String {
        "\(number) \(plural(number, one: "окно", few: "окна", many: "окон"))"
    }

    /// «1 окно ждёт», «4 окна ждут», «5 окон ждут»: окна отсутствующего монитора ждут его.
    public static func windowsWaiting(_ number: Int) -> String {
        "\(windows(number)) \(plural(number, one: "ждёт", few: "ждут", many: "ждут"))"
    }

    /// «3 профиля» — сохранённые расстановки окон (в окне — «профиль»).
    public static func profiles(_ number: Int) -> String {
        "\(number) \(plural(number, one: "профиль", few: "профиля", many: "профилей"))"
    }

    /// Имена в кавычках через запятую, последнее — через «и»: «Первая» и «Вторая»; «Первая», «Вторая» и «Третья».
    public static func quotedNames(_ names: [String]) -> String {
        let quoted = names.map { "«\($0)»" }
        guard let last = quoted.last else { return "" }
        guard quoted.count > 1 else { return last }
        return quoted.dropLast().joined(separator: ", ") + " и " + last
    }

    /// Где: «на левой», «на средней», «на правой», «на ноутбуке» (и с номером: «на левой 2»); монитор с другим именем — «на мониторе
    /// «Dell U2723»». Имена мест назначает слой экранов (`Identity.baseName`); безымянный монитор там — место «экран».
    public static func onScreen(_ slot: SlotID) -> String {
        let (base, suffix) = splitNumber(slot.rawValue)
        let place: String? = switch base {
        case "левая": "левой"
        case "средняя": "средней"
        case "правая": "правой"
        case "ноутбук": "ноутбуке"
        case "экран": "экране"
        default: nil
        }
        guard let place else { return "на мониторе «\(slot.rawValue)»" }
        return "на \(place)\(suffix)"
    }

    /// Чей: «левого монитора», «среднего монитора», «правого монитора», «экрана ноутбука» (и с номером: «левого монитора 2»); монитор с
    /// другим именем — «монитора «Dell U2723»». Для «разрешение левого монитора», «у правого монитора нет разрешения …».
    public static func ofMonitor(_ slot: SlotID) -> String {
        let (base, suffix) = splitNumber(slot.rawValue)
        let owner: String? = switch base {
        case "левая": "левого монитора"
        case "средняя": "среднего монитора"
        case "правая": "правого монитора"
        case "ноутбук": "экрана ноутбука"
        default: nil
        }
        guard let owner else { return "монитора «\(slot.rawValue)»" }
        return "\(owner)\(suffix)"
    }

    /// «левая 2» → («левая», « 2»): место и номер повтора, который `SlotNamer` дописывает к одинаковым местам.
    private static func splitNumber(_ raw: String) -> (base: String, suffix: String) {
        guard let space = raw.lastIndex(of: " "), Int(raw[raw.index(after: space)...]) != nil else { return (raw, "") }
        return (String(raw[..<space]), String(raw[space...]))
    }

    /// Число не отрывается от следующего слова при переносе строки («4 монитора» не разойдутся на две строки): пробел после цифры —
    /// неразрывный.
    public static func keepingNumbersWithWords(_ text: String) -> String {
        text.replacing(#/(\d) /#) { match in "\(match.output.1)\u{00A0}" }
    }

    /// «3 из 4 мониторов», «1 из 1 монитора», «3 из 21 монитора»: после «из» слово согласуется с общим числом.
    public static func monitorsOutOf(_ part: Int, _ whole: Int) -> String {
        "\(part) из \(whole) \(plural(whole, one: "монитора", few: "мониторов", many: "мониторов"))"
    }

    /// Прежнее имя `monitorsOutOf` (им пользуется подпись под столом): текст — «3 из 4 мониторов».
    public static func screensOutOf(_ part: Int, _ whole: Int) -> String {
        monitorsOutOf(part, whole)
    }

    /// «3 из 4» — две величины без единицы.
    public static func outOf(_ part: Int, _ whole: Int) -> String {
        "\(part) из \(whole)"
    }

    /// Сколько прошло: «7 с», «1 мин 5 с», «2 ч 3 мин». Отрицательное считается нулём.
    public static func elapsed(_ seconds: Int) -> String {
        let total = max(0, seconds)
        if total < 60 { return "\(total) с" }
        if total < 3600 {
            let minutes = total / 60
            let rest = total % 60
            return rest == 0 ? "\(minutes) мин" : "\(minutes) мин \(rest) с"
        }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        return minutes == 0 ? "\(hours) ч" : "\(hours) ч \(minutes) мин"
    }

    /// Сколько прошло из предела: «7 с из 45», «1 мин 5 с из 2 мин». Предела нет или он уже пройден (программа ждёт, пока мониторы
    /// перестанут мигать) — только «сколько прошло»: «50 с из 45» выглядело бы ошибкой.
    public static func elapsed(_ seconds: Int, of limit: Int?) -> String {
        let total = max(0, seconds)
        guard let limit, limit > 0, total <= limit else { return elapsed(total) }
        if limit < 60 { return "\(total) с из \(limit)" }
        return "\(elapsed(total)) из \(elapsed(limit))"
    }

    /// Давность: «только что», «5 мин назад», «2 ч назад». Больше суток — пустая строка (покажут дату).
    public static func ago(_ seconds: TimeInterval) -> String? {
        let total = max(0, Int(seconds))
        if total < 60 { return "только что" }
        if total < 3600 { return "\(total / 60) мин назад" }
        if total < 86_400 { return "\(total / 3600) ч назад" }
        return nil
    }

    /// Размер экрана или окна в точках: «2048×1280».
    public static func size(_ width: Int, _ height: Int) -> String {
        "\(width)×\(height)"
    }

    /// «14:32» в заданном часовом поясе.
    public static func clock(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    /// «14:32:07» в заданном часовом поясе (журнал).
    public static func clockWithSeconds(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }

    /// Название дня для разделителя журнала: «Сегодня», «Вчера», «19.10».
    public static func dayName(_ date: Date, now: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        if calendar.isDate(date, inSameDayAs: now) { return "Сегодня" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Вчера"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "dd.MM"
        return formatter.string(from: date)
    }

    /// «сегодня в 14:32», «вчера в 09:10», «19.10 в 15:30».
    public static func dayAndClock(_ date: Date, now: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let time = clock(date, timeZone: timeZone)
        if calendar.isDate(date, inSameDayAs: now) { return "сегодня в \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "вчера в \(time)"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "dd.MM"
        return "\(formatter.string(from: date)) в \(time)"
    }

    /// Когда это было: «только что», «5 мин назад» или, если давно, «вчера в 09:10».
    public static func when(_ date: Date, now: Date, timeZone: TimeZone = .current) -> String {
        if let short = ago(now.timeIntervalSince(date)) { return short }
        return dayAndClock(date, now: now, timeZone: timeZone)
    }
}
