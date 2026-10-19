import MonitorCore

/// Слой экранов: опознание, отпечаток набора, стабилизатор, планировщик применения (чистая логика + порты).
/// Каркас M0: типы появятся в M1 (опознание, хранение) и M3 (стабилизатор, применение).
public enum MonitorDisplaysModule {
    public static let name = "MonitorDisplays"
}
