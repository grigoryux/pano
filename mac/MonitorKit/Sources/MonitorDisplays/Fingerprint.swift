import CryptoKit
import Foundation

/// Отпечаток набора экранов: какие именно экраны сейчас участвуют в рабочем столе.
///
/// Считается только по АКТИВНЫМ экранам (встроенный при закрытой крышке — другой набор, чем при открытой) и
/// не зависит ни от порядка экранов, ни от их номеров в системе (у панели DisplayLink номер новый при каждом
/// подключении), ни от положений и разрешений: это «кто на месте», а не «как стоят».
public enum DisplaySetFingerprint {
    /// Токены `ключ#номер`, отсортированные.
    public static func tokens(for displays: [ObservedDisplay]) -> [String] {
        let active = displays.filter(\.isActive)
        let ordinals = Ordinals.assign(active)
        return active
            .map { "\($0.key)#\(ordinals[$0.runtimeID] ?? 0)" }
            .sorted()
    }

    /// SHA-256 от токенов, соединённых переводом строки, в шестнадцатеричном виде.
    public static func make(for displays: [ObservedDisplay]) -> String {
        make(tokens: tokens(for: displays))
    }

    public static func make(tokens: [String]) -> String {
        let digest = SHA256.hash(data: Data(tokens.sorted().joined(separator: "\n").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Короткий вид для журнала и сообщений.
    public static func short(_ fingerprint: String) -> String {
        String(fingerprint.prefix(12))
    }
}
