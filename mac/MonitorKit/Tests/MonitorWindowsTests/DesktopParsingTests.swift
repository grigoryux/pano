import CoreGraphics
import Foundation
import MonitorCore
import Testing
@testable import MonitorWindows

/// Деревья в том виде, как их строит живой источник из ответа системы и из файла `com.apple.spaces` (строение — по замеру 20.10.2026).
private enum Tree {
    static func space(_ uuid: String, _ id: Int64, type: Int64 = 0) -> SpacesPlist {
        .dictionary(["ManagedSpaceID": .integer(id), "id64": .integer(id), "type": .integer(type), "uuid": .string(uuid)])
    }

    static func monitor(_ identifier: String, _ spaces: [SpacesPlist], current: SpacesPlist?) -> SpacesPlist {
        var item: [String: SpacesPlist] = ["Display Identifier": .string(identifier), "Spaces": .array(spaces)]
        if let current { item["Current Space"] = current }
        return .dictionary(item)
    }

    static func collapsed(_ identifier: String, _ space: SpacesPlist) -> SpacesPlist {
        .dictionary(["Display Identifier": .string(identifier), "Collapsed Space": space])
    }

    static let laptopUUID = "37D8832A-2D66-02CA-B9F7-8F30A301B230"
    static let panelUUID = "A1B2C3D4-0000-1111-2222-333344445555"

    /// Ответ системы: встроенный экран с четырьмя столами (открыт четвёртый) и панель с двумя (открыт первый). Главный экран — по UUID.
    static let system: SpacesPlist = .array([
        monitor(laptopUUID, [space("s6", 6), space("s8", 8), space("s7", 7), space("s9", 9)], current: space("s9", 9)),
        monitor(panelUUID, [space("s28", 28), space("s11", 11)], current: space("s28", 28)),
    ])

    /// Файл: главный экран словом «Main», отключённый экран — «Collapsed Space», окна столов, ключ без `spans-displays`.
    static func file(monitors: [SpacesPlist]? = nil, properties: SpacesPlist? = nil) -> SpacesPlist {
        let management: SpacesPlist = .dictionary([
            "Age": .real(64423.6), "Management Mode": .integer(1),
            "Monitors": .array(monitors ?? [
                monitor("Main", [space("s6", 6), space("s8", 8)], current: space("s6", 6)),
                collapsed("DEAD0000-OLD-PANEL", space("s18", 18)),
                monitor(panelUUID, [space("s28", 28), space("s11", 11)], current: space("s28", 28)),
            ]),
        ])
        return .dictionary([
            "Management Data": management,
            "Space Properties": properties ?? .array([
                .dictionary(["name": .string("s6"), "windows": .array([.integer(125), .integer(124), .integer(501)])]),
                .dictionary(["name": .string("s8"), "windows": .array([.integer(125), .integer(124), .integer(502), .integer(503)])]),
                .dictionary(["name": .string("s28"), "windows": .array([.integer(601)])]),
            ]),
        ])
    }
}

@Suite("Рабочие столы: разбор ответа системы и файла настроек")
struct DesktopParsingTests {
    @Test("Ответ системы: экраны по UUID (и главный тоже), столы по порядку Mission Control, открытый стол, номера столов системы")
    func systemAnswer() throws {
        let monitors = try #require(SpacesConfigParser.monitors(Tree.system))
        #expect(monitors.map(\.identifier) == [Tree.laptopUUID, Tree.panelUUID])
        #expect(monitors[0].spaces.map(\.uuid) == ["s6", "s8", "s7", "s9"], "порядок Mission Control, а не номеров системы")
        #expect(monitors[0].spaces.map(\.systemID) == [6, 8, 7, 9])
        #expect(monitors[0].current == "s9" && monitors[1].current == "s28")
        #expect(monitors.allSatisfy { $0.spaces.allSatisfy { !$0.isFullScreen } })
    }

    @Test("Файл: главный экран — словом «Main», отключённый экран («Collapsed Space») пропущен, окна столов прочитаны")
    func fileContents() throws {
        let file = try #require(SpacesConfigParser.file(Tree.file(), spansDisplays: nil))
        #expect(file.monitors.map(\.identifier) == ["Main", Tree.panelUUID], "отключённого экрана нет")
        #expect(file.monitors[0].spaces.map(\.uuid) == ["s6", "s8"])
        #expect(file.windowsBySpace["s8"] == [125, 124, 502, 503])
        #expect(file.spansDisplays == false, "ключа нет — у каждого экрана свои столы, как по умолчанию")
    }

    @Test("«Одни столы на все экраны»: в файле — по ключу spans-displays (флаг или число 1); у точного источника — один экран в ответе при двух активных и больше")
    func sharedAcrossScreens() throws {
        #expect(SpacesConfigParser.file(Tree.file(), spansDisplays: .bool(true))?.spansDisplays == true)
        #expect(SpacesConfigParser.file(Tree.file(), spansDisplays: .integer(1))?.spansDisplays == true)
        #expect(SpacesConfigParser.file(Tree.file(), spansDisplays: .bool(false))?.spansDisplays == false)
        #expect(SpacesConfigParser.sharedAcrossScreens(monitorCount: 1, activeDisplays: 3))
        #expect(!SpacesConfigParser.sharedAcrossScreens(monitorCount: 1, activeDisplays: 1), "один экран — и столы его собственные")
        #expect(!SpacesConfigParser.sharedAcrossScreens(monitorCount: 4, activeDisplays: 4))
        // Слово «Main» ничего не говорит об общих столах: файл зовёт так главный экран и при отдельных столах.
        let file = try #require(SpacesConfigParser.file(Tree.file(), spansDisplays: nil))
        #expect(file.monitors.contains { $0.identifier == "Main" } && !file.spansDisplays)
    }

    @Test("Стол программы во весь экран — type 4; пустой ключ стола \"\" — законный ключ; type нет — обычный стол")
    func fullScreenAndEmptyKey() throws {
        let answer: SpacesPlist = .array([
            Tree.monitor(Tree.panelUUID, [
                Tree.space("", 3), Tree.space("fs", 41, type: 4), Tree.space("plain", 42),
                .dictionary(["ManagedSpaceID": .integer(43), "uuid": .string("no-type")]),
            ], current: Tree.space("", 3)),
        ])
        let monitor = try #require(SpacesConfigParser.monitors(answer)?.first)
        #expect(monitor.spaces.map(\.uuid) == ["", "fs", "plain", "no-type"])
        #expect(monitor.spaces.map(\.isFullScreen) == [false, true, false, false])
        #expect(monitor.current == "", "открыт стол с пустым ключом")
    }

    @Test("Номер стола системы — ManagedSpaceID, а если его нет — id64")
    func systemIDFallsBackToId64() throws {
        let answer: SpacesPlist = .array([
            Tree.monitor(Tree.panelUUID, [.dictionary(["id64": .integer(77), "type": .integer(0), "uuid": .string("x")])], current: nil),
        ])
        let monitor = try #require(SpacesConfigParser.monitors(answer)?.first)
        #expect(monitor.spaces.first?.systemID == 77 && monitor.current == nil)
    }

    @Test("Мусор — «нет данных», без падения: не массив, элемент не словарь, нет имени экрана, столы не массив или пусты, у стола нет ключа или номера, type не число, открытый стол не словарь, экранов нет")
    func garbageIsNoData() {
        let good = Tree.space("a", 1)
        let broken: [(String, SpacesPlist)] = [
            ("словарь вместо массива", .dictionary(["Monitors": .array([])])),
            ("строка", .string("Spaces")),
            ("незнакомый тип", .other),
            ("пустой массив", .array([])),
            ("элемент — число", .array([.integer(1)])),
            ("нет имени экрана", .array([.dictionary(["Spaces": .array([good])])])),
            ("имя экрана — число", .array([.dictionary(["Display Identifier": .integer(5), "Spaces": .array([good])])])),
            ("ни столов, ни «Collapsed Space»", .array([.dictionary(["Display Identifier": .string("Main")])])),
            ("столы — словарь", .array([.dictionary(["Display Identifier": .string("Main"), "Spaces": .dictionary([:])])])),
            ("столы пусты", .array([Tree.monitor("Main", [], current: nil)])),
            ("стол — строка", .array([Tree.monitor("Main", [.string("a")], current: nil)])),
            ("у стола нет ключа", .array([Tree.monitor("Main", [.dictionary(["ManagedSpaceID": .integer(1)])], current: nil)])),
            ("ключ стола — число", .array([Tree.monitor("Main", [.dictionary(["ManagedSpaceID": .integer(1), "uuid": .integer(1)])], current: nil)])),
            ("у стола нет номера", .array([Tree.monitor("Main", [.dictionary(["uuid": .string("a")])], current: nil)])),
            ("type — строка", .array([Tree.monitor("Main", [.dictionary(["ManagedSpaceID": .integer(1), "uuid": .string("a"), "type": .string("0")])], current: nil)])),
            ("открытый стол — массив", .array([Tree.monitor("Main", [good], current: .array([good]))])),
            ("у открытого стола нет ключа", .array([Tree.monitor("Main", [good], current: .dictionary(["ManagedSpaceID": .integer(1)]))])),
            ("незнакомый тип внутри", .array([Tree.monitor("Main", [.other], current: nil)])),
            ("только отключённые экраны", .array([Tree.collapsed("Main", good)])),
        ]
        for (what, tree) in broken {
            #expect(SpacesConfigParser.monitors(tree) == nil, "\(what): должно быть «нет данных»")
        }
        let brokenFiles: [(String, SpacesPlist)] = [
            ("не словарь", .array([])),
            ("нет Management Data", .dictionary(["Space Properties": .array([])])),
            ("Management Data — массив", .dictionary(["Management Data": .array([])])),
            ("нет Monitors", .dictionary(["Management Data": .dictionary([:])])),
            ("Monitors — мусор", .dictionary(["Management Data": .dictionary(["Monitors": .string("x")])])),
            ("Space Properties — словарь", Tree.file(properties: .dictionary([:]))),
        ]
        for (what, tree) in brokenFiles {
            #expect(SpacesConfigParser.file(tree, spansDisplays: nil) == nil, "файл, \(what): должно быть «нет данных»")
        }
    }

    @Test("Кривые записи окон столов в файле пропускаются, а не ломают файл: без имени, номера окон не числа")
    func fileSkipsBrokenSpaceProperties() throws {
        let properties: SpacesPlist = .array([
            .dictionary(["windows": .array([.integer(1)])]),
            .dictionary(["name": .string("s6"), "windows": .array([.string("x"), .integer(501), .real(502)])]),
            .integer(3),
        ])
        let file = try #require(SpacesConfigParser.file(Tree.file(properties: properties), spansDisplays: nil))
        #expect(file.windowsBySpace == ["s6": [501, 502]])
    }

    // MARK: Файл: открытый стол и столы окон

    @Test("Открытый стол по файлу — по окнам, которые сейчас на экране: файл отстаёт, а окна видны сразу")
    func fileCurrentFollowsVisibleWindows() throws {
        let file = try #require(SpacesConfigParser.file(Tree.file(), spansDisplays: nil))
        #expect(file.monitors[0].current == "s6", "файл считает открытым первый")
        // Владелец ушёл на второй стол: видны окна 502 и 503 (и служебные 124, 125, записанные за обоими столами).
        let moved = file.currentByVisibleWindows([124, 125, 502, 503])
        #expect(moved[0].current == "s8")
        #expect(moved[1].current == "s28", "второй экран не тронут")
    }

    @Test("Открытый стол по файлу не различился — остаётся поле файла: видны только служебные окна (они за всеми столами), не видно ничего, поровну")
    func fileCurrentFallsBackToTheField() throws {
        let file = try #require(SpacesConfigParser.file(Tree.file(), spansDisplays: nil))
        #expect(file.currentByVisibleWindows([124, 125])[0].current == "s6")
        #expect(file.currentByVisibleWindows([])[0].current == "s6")
        #expect(file.currentByVisibleWindows([501, 502])[0].current == "s6", "поровну — не угадываем")
    }

    @Test("Столы окон по файлу: окно за одним столом — он, за двумя — оба; нового окна в файле нет — ответа о нём нет")
    func fileWindowDesktops() throws {
        let file = try #require(SpacesConfigParser.file(Tree.file(), spansDisplays: nil))
        let answers = file.desktops(of: [501, 124, 999])
        #expect(answers[501] == ["s6"])
        #expect(answers[124] == ["s6", "s8"])
        #expect(answers[999] == nil, "файл отстаёт: нового окна в нём нет — «неизвестно»")
        #expect(file.desktops(of: []).isEmpty)
    }

    // MARK: Экран ответа → подключённый экран

    @Test("Экран ответа → подключённый экран: «Main» — главный; UUID — сверкой с подключёнными (без учёта регистра); не сошлось — номера нет")
    func displayMatching() {
        let displays = [
            OnlineDisplay(runtimeID: 1, uuid: Tree.laptopUUID, bounds: CGRect(x: 0, y: 0, width: 2056, height: 1329)),
            OnlineDisplay(runtimeID: 8, uuid: Tree.panelUUID, bounds: CGRect(x: 2056, y: -1516, width: 2560, height: 1600)),
        ]
        let main = SpacesDisplayMatcher.resolve("Main", displays: displays, mainID: 1)
        #expect(main == DisplayRef(runtimeID: 1, bounds: displays[0].bounds, isMain: true))
        let byUUID = SpacesDisplayMatcher.resolve(Tree.laptopUUID, displays: displays, mainID: 1)
        #expect(byUUID == DisplayRef(runtimeID: 1, bounds: displays[0].bounds), "главный экран точного источника — по UUID")
        #expect(SpacesDisplayMatcher.resolve(Tree.panelUUID.lowercased(), displays: displays, mainID: 1).runtimeID == 8)
        #expect(SpacesDisplayMatcher.resolve("FFFF0000-GONE", displays: displays, mainID: 1) == DisplayRef(runtimeID: nil))
    }

    @Test("Раскладка из разбора: номера столов системы отброшены, ключи остались; ни один экран не сошёлся с подключёнными — ответа нет")
    func readingFromParsedMonitors() throws {
        let monitors = try #require(SpacesConfigParser.monitors(Tree.system))
        let displays = [OnlineDisplay(runtimeID: 8, uuid: Tree.panelUUID, bounds: CGRect(x: 2056, y: -1516, width: 2560, height: 1600))]
        let reading = try #require(SpacesDisplayMatcher.reading(source: .exact, monitors: monitors, displays: displays, mainID: 1, sharedAcrossScreens: false))
        #expect(reading.source == .exact)
        #expect(reading.monitors.map(\.display.runtimeID) == [nil, 8], "встроенного нет среди подключённых — без номера")
        #expect(reading.monitors[1].spaces == [SpaceEntry(uuid: "s28"), SpaceEntry(uuid: "s11")])
        #expect(reading.monitors[1].current == "s28")
        let strangers = [OnlineDisplay(runtimeID: 30, uuid: "0000-TV", bounds: .zero)]
        #expect(SpacesDisplayMatcher.reading(source: .exact, monitors: monitors, displays: strangers, mainID: 30, sharedAcrossScreens: false) == nil,
                "ответ описывает не эти экраны")
    }
}
