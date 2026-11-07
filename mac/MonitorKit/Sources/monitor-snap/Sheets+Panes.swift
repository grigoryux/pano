import Foundation
import MonitorCore
import MonitorDesign
import MonitorFeatures
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Листы панелей: четыре состояния чек-листа прав, восемь состояний холста, расстановки (и перенос с прежних мониторов), настройки.
// ═══════════════════════════════════════════════════════════════════════════════

// MARK: - Права

@MainActor
func permissionSheets() -> [Sheet] {
    let states: [(String, PermissionState, Bool)] = [
        ("1 · не проверено", .unknown, false),
        ("2 · выдано", .granted, false),
        ("3 · не выдано", .notGranted, false),
        ("4 · выдано прежней сборке", .grantedToEarlierBuild, false),
    ]
    return [
        Sheet(
            name: "permissions", width: 1260,
            view: AnyView(
                SheetFrame(title: "Права · четыре состояния чек-листа", subtitle: "Системный запрос показывает только кнопка «Выдать доступ…»") {
                    VStack(alignment: .leading, spacing: 30) {
                        ForEach(chunked(states, by: 2), id: \.first?.0) { pair in
                            HStack(alignment: .top, spacing: 30) {
                                ForEach(pair, id: \.0) { item in
                                    VStack(alignment: .leading, spacing: 8) {
                                        CellLabel(text: item.0)
                                        PanelMock(width: 580) {
                                            PaneView(pane: .permissions, model: AppModel.showcase {
                                                $0.permission = item.1
                                                $0.isProbingPermission = item.2
                                            })
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            )
        ),
    ]
}

// MARK: - Холст

@MainActor
func canvasSheets() -> [Sheet] {
    let now = MonitorFixtures.referenceNow
    let icons = SystemAppIcons()
    var duplicate = MonitorFixtures.duplicateSet
    duplicate.desks = MonitorFixtures.newTripleDesks()
    let states: [(String, MonitorsCanvasModel, [SlotID: String], Bool)] = [
        ("1 · полный набор, окон нет", MonitorFixtures.completeSet, [:], false),
        ("2 · одного экрана нет — пунктиром", MonitorFixtures.missingRight, [:], false),
        ("3 · панель DisplayLink опаздывает: ждём 7 с", MonitorFixtures.lateRight(waitingFor: 7), [:], false),
        ("4 · окна открытых столов; два не на своих местах — в оранжевой рамке", MonitorFixtures.withWindows, [:], false),
        ("5 · на левой показан неоткрытый стол 2 (выбран точкой)", MonitorFixtures.withWindows, [MonitorFixtures.left: MonitorFixtures.Desks.left2], false),
        ("6 · «Что изменится»: пунктир — куда встанут окна, точек нет", MonitorFixtures.withWindows, [:], true),
        ("7 · новый тройной: второй вход TriFold-M — сплошная оранжевая рамка и «второй вход»", duplicate, [:], false),
        ("8 · левая на месте средней, средней нет: её пунктир вытолкнут из-под плитки левой", MonitorFixtures.ghostShifted, [:], false),
    ]
    return [
        Sheet(
            name: "canvas-states", width: 1300,
            view: AnyView(
                SheetFrame(title: "Стол · состояния", subtitle: "Общие координаты: встроенный (0, 0) 2056×1329; средняя (0, −1280); левая (−2048, −1280); правая (2056, −1421) 2560×1600; в 7 — новые панели 2560×1440 и второй вход средней 1280×720 слева сверху. Плитки ровные, без градиентов") {
                    VStack(alignment: .leading, spacing: 30) {
                        ForEach(chunked(states, by: 2), id: \.first?.0) { pair in
                            HStack(alignment: .top, spacing: 30) {
                                ForEach(pair, id: \.0) { item in
                                    VStack(alignment: .leading, spacing: 8) {
                                        CellLabel(text: item.0)
                                        CanvasCard(canvas: item.1, now: now, icons: icons, viewedDesktops: item.2, showsGhosts: item.3)
                                            .frame(width: 600)
                                    }
                                }
                            }
                        }
                    }
                }
            )
        ),
        Sheet(
            name: "canvas-missing-with-windows", width: 700,
            view: AnyView(
                SheetFrame(title: "Холст · правой нет, её четыре окна ждут на пунктире", subtitle: "Окна вернутся, когда экран появится") {
                    CanvasCard(canvas: MonitorFixtures.missingRightWithWindows, now: now, icons: icons)
                        .frame(width: 640)
                }
            )
        ),
    ]
}

// MARK: - Расстановки, настройки

@MainActor
func paneSheets() -> [Sheet] {
    return permissionSheets() + canvasSheets() + [
        Sheet(
            name: "profiles", width: 1340,
            view: AnyView(
                SheetFrame(title: "Расстановки", subtitle: "Слева — расстановки этих мониторов (выбрана «Работа») и наборы мониторов, под ними — новые мониторы: «С прежних мониторов» и «Перенести»; справа — переименование, вопрос удаления расстановки, вопрос удаления набора, пустой список") {
                    HStack(alignment: .top, spacing: 30) {
                        VStack(spacing: 30) {
                            PanelMock(width: 640) { PaneView(pane: .profiles, model: AppModel.showcase { _ in }) }
                            PanelMock(width: 640) { PaneView(pane: .profiles, model: AppModel.showcase { $0.newMonitors(.carry) }) }
                        }
                        VStack(spacing: 30) {
                            PanelMock(width: 640) {
                                PaneView(pane: .profiles, model: AppModel.showcase { values in
                                    values.renamingArrangement = "arr-work"
                                    values.arrangementDraft = "Работа · большой экран"
                                })
                            }
                            PanelMock(width: 640) {
                                PaneView(pane: .profiles, model: AppModel.showcase { $0.pendingArrangementDeletion = "arr-edit" })
                            }
                            PanelMock(width: 640) {
                                PaneView(pane: .profiles, model: AppModel.showcase { $0.pendingDeletion = "2be8d5a90c11" })
                            }
                            PanelMock(width: 640) {
                                PaneView(pane: .profiles, model: AppModel.showcase { $0.profiles = [] })
                            }
                        }
                    }
                }
            )
        ),
        Sheet(
            name: "settings", width: 1340,
            view: AnyView(
                SheetFrame(title: "Настройки", subtitle: "Слева — как сейчас; справа — «Возвращать после сна» выключено, вход при загрузке ждёт разрешения в «Объектах входа», паузы изменены, два монитора затемнены") {
                    HStack(alignment: .top, spacing: 30) {
                        PanelMock(width: 640) {
                            PaneView(pane: .settings, model: AppModel.showcase { $0.pane = .settings })
                        }
                        PanelMock(width: 640) {
                            PaneView(pane: .settings, model: AppModel.showcase {
                                $0.pane = .settings
                                $0.settings = AppSettingsValues(
                                    autoRestore: false,
                                    tuning: RestoreTuning(settleSeconds: 5, settleAfterWakeSeconds: 10, unknownSetSeconds: 10, partialSetSeconds: 90),
                                    dimming: [MonitorFixtures.left.rawValue: 30, MonitorFixtures.right.rawValue: 60]
                                )
                                $0.login = LoginItemState(enabled: false, needsApproval: true)
                            })
                        }
                    }
                }
            )
        ),
        Sheet(
            name: "settings-pointer", width: 1340,
            view: AnyView(
                SheetFrame(title: "Настройки · скорость курсора", subtitle: "Слева сверху — выключено, прежняя фоновая программа ещё стоит; справа сверху — работает, запуск при входе выключен; слева снизу — ползунок системы не на максимуме; справа снизу — не вышло") {
                    VStack(alignment: .leading, spacing: 30) {
                        HStack(alignment: .top, spacing: 30) {
                            PanelMock(width: 640) {
                                PaneView(pane: .settings, model: AppModel.showcase {
                                    $0.pane = .settings
                                    $0.pointerSpeed = .legacyHelperRunning
                                })
                            }
                            PanelMock(width: 640) {
                                PaneView(pane: .settings, model: AppModel.showcase {
                                    $0.pane = .settings
                                    $0.settings = AppSettingsValues(autoRestore: true, pointerSpeed: PointerSpeedSetting(enabled: true, percent: 45))
                                    $0.login = LoginItemState(enabled: false)
                                    $0.pointerSpeed = .active
                                })
                            }
                        }
                        HStack(alignment: .top, spacing: 30) {
                            PanelMock(width: 640) {
                                PaneView(pane: .settings, model: AppModel.showcase {
                                    $0.pane = .settings
                                    $0.settings = AppSettingsValues(autoRestore: true, pointerSpeed: PointerSpeedSetting(enabled: true, percent: 70))
                                    $0.pointerSpeed = .needsMaximum
                                })
                            }
                            PanelMock(width: 640) {
                                PaneView(pane: .settings, model: AppModel.showcase {
                                    $0.pane = .settings
                                    $0.settings = AppSettingsValues(autoRestore: true, pointerSpeed: PointerSpeedSetting(enabled: true, percent: 100))
                                    $0.pointerSpeed = .failed("Скоростью курсора уже управляет другая программа. Выключите в ней ускорение и повторите.")
                                })
                            }
                        }
                    }
                }
            )
        ),
        Sheet(
            name: "settings-writecheck", width: 1340,
            view: AnyView(
                SheetFrame(title: "Настройки · проверка мониторов", subtitle: "Слева — ждёт подтверждения (мониторы сдвинутся); справа — идёт проверка. Итог последней проверки остаётся в панели") {
                    HStack(alignment: .top, spacing: 30) {
                        PanelMock(width: 640) {
                            PaneView(pane: .settings, model: AppModel.showcase {
                                $0.pane = .settings
                                $0.settingsAdvancedOpen = true
                                $0.pendingWriteCheck = .swapNeighbors
                                $0.lastWriteCheck = WriteCheckRecord(
                                    check: .nudgeRightmost,
                                    result: .done(message: "macOS слушается: мониторы сдвинулись, продержались и вернулись на места."),
                                    at: MonitorFixtures.referenceNow.addingTimeInterval(-9 * 60))
                            })
                        }
                        PanelMock(width: 640) {
                            PaneView(pane: .settings, model: AppModel.showcase {
                                $0.pane = .settings
                                $0.settingsAdvancedOpen = true
                                $0.activity = .checkingWrite
                            })
                        }
                    }
                }
            )
        ),
        Sheet(
            name: "settings-writecheck-busy", width: 1340,
            view: AnyView(
                SheetFrame(title: "Подтверждения · пока идёт другое действие", subtitle: "Вопрос задан, а из меню уже запустили «Применить сейчас»: «Начать» и «Удалить» погасли (нажать нельзя), «Отмена» работает; действие кончится — кнопки оживут") {
                    HStack(alignment: .top, spacing: 30) {
                        PanelMock(width: 640) {
                            PaneView(pane: .settings, model: AppModel.showcase {
                                $0.pane = .settings
                                $0.settingsAdvancedOpen = true
                                $0.pendingWriteCheck = .swapNeighbors
                                $0.activity = .applyingLayout
                            })
                        }
                        PanelMock(width: 640) {
                            PaneView(pane: .profiles, model: AppModel.showcase {
                                $0.pane = .profiles
                                $0.pendingDeletion = "2be8d5a90c11"
                                $0.activity = .applyingLayout
                            })
                        }
                    }
                }
            )
        ),
        Sheet(
            name: "settings-writecheck-result", width: 1340,
            view: AnyView(
                SheetFrame(title: "Настройки · итоги проверки мониторов", subtitle: "Слева — macOS не слушается (красное, с советом); справа — положение мониторов ещё не запомнено, проверка недоступна и сказано почему") {
                    HStack(alignment: .top, spacing: 30) {
                        PanelMock(width: 640) {
                            PaneView(pane: .settings, model: AppModel.showcase {
                                $0.pane = .settings
                                $0.settingsAdvancedOpen = true
                                $0.lastWriteCheck = WriteCheckRecord(
                                    check: .swapNeighbors,
                                    result: .failed("macOS сразу вернула своё положение мониторов — на этих мониторах PANO не удержит расстановку"),
                                    at: MonitorFixtures.referenceNow.addingTimeInterval(-45))
                            })
                        }
                        PanelMock(width: 640) {
                            PaneView(pane: .settings, model: AppModel.showcase {
                                $0.pane = .settings
                                $0.settingsAdvancedOpen = true
                                $0.display = DisplayLayerState(status: .noProfile, hasProfile: false, setIsComplete: true)
                            })
                        }
                    }
                }
            )
        ),
    ]
}
