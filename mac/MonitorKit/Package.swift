// swift-tools-version: 6.2
//
// MonitorKit — всё, что есть у Monitor, кроме тонкой оболочки приложения.
//
// Слои (зависимости только сверху вниз):
//   MonitorFeatures — модель приложения, меню, окно, холст мониторов, чек-лист прав
//     ├─ MonitorDisplays — опознание экранов, отпечаток набора, стабилизатор, планировщик применения (чистая логика + порты)
//     ├─ MonitorWindows  — записи окон, условия снимка, сопоставление, планировщик восстановления (чистая логика + порты)
//     ├─ MonitorDesign   — токены, снимки вида (ничего не знает о данных); подмножество оформления DeskOS
//     └─ MonitorCore     — атомарное хранение, журнал событий, пути, ручные часы, общие значения (SlotID, DisplayPhase)
//   MonitorBridge — переводчики между слоями и окном: службы экранов и окон → порты `MonitorFeatures` (значения для окна);
//                без обращений к системе, проверяется на подставных мирах
//   MonitorMac — настоящие реализации портов: CoreGraphics, Accessibility, права, вход при загрузке;
//                подключается только оболочкой программы (App/), `MonitorFeatures` её не знает: всё проверяется без экрана.
//                Сами вызовы системы тестами не покрыты (их проверяют самопроверки программы в гейте); MonitorMacTests берут
//                только то, что в живом слое решается без Accessibility и экрана: подставные порты и ручные часы
//   monitor-snap — листы состояний в PNG без окон (swift run monitor-snap)
//
// Источник перенесённого оформления и хранения — DeskOS (рабочая копия deskos/tyler, коммит 0e5337c);
// зависимости от пакета DeskOS нет нарочно: там тянется TDLib на ~300 МБ.

import PackageDescription

let settings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
]

let package = Package(
    name: "MonitorKit",
    defaultLocalization: "ru",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "MonitorCore", targets: ["MonitorCore"]),
        .library(name: "MonitorDisplays", targets: ["MonitorDisplays"]),
        .library(name: "MonitorWindows", targets: ["MonitorWindows"]),
        .library(name: "MonitorBridge", targets: ["MonitorBridge"]),
        .library(name: "MonitorMac", targets: ["MonitorMac"]),
        .library(name: "MonitorDesign", targets: ["MonitorDesign"]),
        .library(name: "MonitorFeatures", targets: ["MonitorFeatures"]),
        .executable(name: "monitor-snap", targets: ["monitor-snap"]),
    ],
    targets: [
        .target(
            name: "MonitorCore",
            swiftSettings: settings
        ),
        .target(
            name: "MonitorDisplays",
            dependencies: ["MonitorCore"],
            swiftSettings: settings
        ),
        .target(
            name: "MonitorWindows",
            dependencies: ["MonitorCore"],
            swiftSettings: settings
        ),
        .target(
            name: "MonitorBridge",
            dependencies: ["MonitorCore", "MonitorDisplays", "MonitorWindows", "MonitorFeatures"],
            swiftSettings: settings
        ),
        .target(
            name: "MonitorMac",
            dependencies: ["MonitorCore", "MonitorDisplays", "MonitorWindows"],
            swiftSettings: settings
        ),
        .target(
            name: "MonitorDesign",
            swiftSettings: settings
        ),
        .target(
            name: "MonitorFeatures",
            dependencies: ["MonitorCore", "MonitorDisplays", "MonitorWindows", "MonitorDesign"],
            swiftSettings: settings
        ),
        .executableTarget(
            name: "monitor-snap",
            dependencies: ["MonitorCore", "MonitorDesign", "MonitorFeatures"],
            swiftSettings: settings
        ),
        .testTarget(
            name: "MonitorCoreTests",
            dependencies: ["MonitorCore"],
            swiftSettings: settings
        ),
        .testTarget(
            name: "MonitorDisplaysTests",
            dependencies: ["MonitorCore", "MonitorDisplays"],
            swiftSettings: settings
        ),
        .testTarget(
            name: "MonitorWindowsTests",
            dependencies: ["MonitorCore", "MonitorWindows"],
            swiftSettings: settings
        ),
        .testTarget(
            name: "MonitorMacTests",
            dependencies: ["MonitorCore", "MonitorDisplays", "MonitorWindows", "MonitorMac"],
            swiftSettings: settings
        ),
        .testTarget(
            name: "MonitorFeaturesTests",
            dependencies: ["MonitorCore", "MonitorDisplays", "MonitorWindows", "MonitorDesign", "MonitorFeatures"],
            swiftSettings: settings
        ),
        .testTarget(
            name: "MonitorBridgeTests",
            dependencies: ["MonitorCore", "MonitorDisplays", "MonitorWindows", "MonitorFeatures", "MonitorBridge"],
            swiftSettings: settings
        ),
        .testTarget(
            name: "MonitorSnapshotTests",
            dependencies: ["MonitorCore", "MonitorDesign", "MonitorFeatures"],
            swiftSettings: settings
        ),
    ],
    swiftLanguageModes: [.v6]
)
