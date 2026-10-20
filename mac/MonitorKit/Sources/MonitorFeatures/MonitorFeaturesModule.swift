/// Модель приложения, меню, окно, холст мониторов, чек-лист прав.
///
/// Слой знает только `MonitorCore` и `MonitorDesign`: настоящие службы экранов и окон подключаются потом через
/// небольшие порты (`Ports/Ports.swift`), поэтому всё здесь проверяется без экрана и без настоящих служб.
public enum MonitorFeaturesModule {
    public static let name = "MonitorFeatures"
}
