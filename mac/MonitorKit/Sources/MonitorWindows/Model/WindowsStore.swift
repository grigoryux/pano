import Foundation
import MonitorCore

/// Хранилище профилей окон (`windows.json`) поверх `JSONStore`: атомарная запись, копия `.bak`, битый файл
/// откладывается в сторону. Сверх этого — решение о версии схемы: файл более новой схемы НЕ читается и НЕ
/// перезаписывается (программа работает с пустыми профилями в памяти, а файл остаётся нетронутым, пока владелец
/// не поставит свежую сборку).
public struct WindowsStore: Sendable {
    public enum LoadResult: Sendable, Equatable {
        /// Файла нет — первый запуск.
        case fresh
        case loaded(WindowsDocument)
        /// Основной файл не прочитался, взята копия `.bak`.
        case recoveredFromBackup(WindowsDocument)
        /// Не прочитались ни файл, ни копия; битый файл отложен (если удалось). Работаем с пустым.
        case corrupt(movedTo: URL?)
        /// Файл записан более новой сборкой: только чтение, запись запрещена.
        case newerSchema(found: Int)

        /// Документ, с которым надо работать; для `.corrupt`, `.fresh` и `.newerSchema` — пустой.
        public var document: WindowsDocument {
            switch self {
            case .loaded(let document), .recoveredFromBackup(let document): document
            case .fresh, .corrupt, .newerSchema: WindowsDocument()
            }
        }

        /// Писать в файл можно только пока он не чужой более новой схемы.
        public var isWritable: Bool {
            if case .newerSchema = self { return false }
            return true
        }
    }

    public let url: URL
    private let store: JSONStore<WindowsDocument>

    public init(url: URL) {
        self.url = url
        self.store = JSONStore<WindowsDocument>(url: url)
    }

    private struct SchemaProbe: Decodable {
        var schemaVersion: Int
    }

    /// Версию читаем отдельно и ДО `JSONStore.load`: тот, не сумев разобрать чужую схему целиком, отложил бы файл как
    /// битый, а это уже потеря данных для более новой сборки.
    public func load(now: Date = Date()) -> LoadResult {
        if let data = try? Data(contentsOf: url),
           let probe = try? JSONStore<WindowsDocument>.makeDecoder().decode(SchemaProbe.self, from: data),
           probe.schemaVersion > WindowsDocument.currentSchemaVersion {
            return .newerSchema(found: probe.schemaVersion)
        }
        switch store.load(now: now) {
        case .missing: return .fresh
        case .loaded(let document): return .loaded(document)
        case .recoveredFromBackup(let document): return .recoveredFromBackup(document)
        case .corrupt(let moved): return .corrupt(movedTo: moved)
        }
    }

    public func save(_ document: WindowsDocument) throws {
        try store.save(document)
    }
}
