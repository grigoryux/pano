import MonitorCore

/// Слой окон: записи окон и профили, условия снимка (`CaptureGate`), сопоставление, планировщик восстановления,
/// координатор и порты (чистая логика + порты). Настоящие реализации портов — в MonitorMac/Windows/.
public enum MonitorWindowsModule {
    public static let name = "MonitorWindows"
}
