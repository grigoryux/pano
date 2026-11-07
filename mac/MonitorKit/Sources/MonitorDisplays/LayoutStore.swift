import CoreGraphics
import Foundation
import MonitorCore

/// Хранилище раскладок (`layouts.json`): загрузка с восстановлением и явное сохранение. Автообучения нет:
/// профиль появляется и обновляется только по действию владельца.
///
/// Правила файла (как в плане): основной файл → копия `.bak` → чистый лист. Битый файл откладывается в
/// `layouts.json.bad-<время>`, начинается чистый лист (профилей нет, автоприменение выключено; выбор владельца из настроек окна
/// слой получает при запуске). Файл от более новой версии читается,
/// но не пишется (и не откладывается): его нельзя испортить.
public actor LayoutStore {
    public enum LoadState: Sendable, Equatable {
        /// Файла не было: первый запуск.
        case fresh
        case loaded
        case recoveredFromBackup
        /// Битый файл отложен (адрес, если удалось), начато с чистого листа.
        case corruptMovedAside(URL?)
        case readOnlyNewerSchema(Int)
    }

    public enum StoreError: Error, Equatable {
        case readOnly
        case noDisplays
        case unknownProfile
        /// Раскладку успели изменить другим действием между чтением и записью: чужую правку не затираем.
        case conflict
        case io(String)
        /// Два подключённых монитора записаны на одно место (одноимённые мониторы делят места), и место досталось другому: вторую
        /// запись того же монитора не заводим и ничего не пишем — владелец отключает лишний.
        case slotCollision(SlotID)
    }

    public let url: URL
    private let store: JSONStore<LayoutDocument>
    private let sink: any EventSink
    private let now: @Sendable () -> Date

    public private(set) var document = LayoutDocument()
    public private(set) var loadState: LoadState = .fresh
    /// Файл уже прочитан. Пока нет, `document` — пустой лист, и ЗАПИСЫВАТЬ его нельзя: настройка, пришедшая раньше первого
    /// чтения (окно шлёт её при запуске), затёрла бы сохранённые раскладки пустым документом.
    private var isLoaded = false

    public init(url: URL, sink: any EventSink = NullEventSink(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.url = url
        self.store = JSONStore<LayoutDocument>(url: url)
        self.sink = sink
        self.now = now
    }

    private struct Header: Decodable {
        var schemaVersion: Int
    }

    /// Читает файл БЕЗ каких-либо изменений (для самопроверок): нечитаемый файл не откладывается в сторону.
    /// nil — файла нет или он не читается.
    public static func peek(url: URL) -> LayoutDocument? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONStore<LayoutDocument>.makeDecoder().decode(LayoutDocument.self, from: data)
    }

    /// Документ, прочитанный с диска (при первом обращении читает сам). Для тех, кто спрашивает хранилище до `load()`.
    public func current() -> LayoutDocument {
        ensureLoaded()
        return document
    }

    private func ensureLoaded() {
        if !isLoaded { load() }
    }

    /// Читает файл. Можно вызывать повторно: состояние перечитывается заново.
    @discardableResult
    public func load() -> LoadState {
        isLoaded = true
        if let data = try? Data(contentsOf: url),
           let header = try? JSONDecoder().decode(Header.self, from: data),
           header.schemaVersion > LayoutDocument.currentSchema {
            document = (try? JSONStore<LayoutDocument>.makeDecoder().decode(LayoutDocument.self, from: data))
                ?? LayoutDocument(schemaVersion: header.schemaVersion)
            document.schemaVersion = header.schemaVersion
            loadState = .readOnlyNewerSchema(header.schemaVersion)
        } else {
            switch store.load(now: now()) {
            case .missing:
                document = LayoutDocument()
                loadState = .fresh
            case .loaded(let loaded):
                document = loaded
                loadState = .loaded
            case .recoveredFromBackup(let loaded):
                document = loaded
                loadState = .recoveredFromBackup
            case .corrupt(let moved):
                document = LayoutDocument()
                loadState = .corruptMovedAside(moved)
            }
        }
        sink.record(LogEvent("layout.load", ["state": .string(Self.name(of: loadState)), "profiles": .int(document.profiles.count)], at: now()))
        return loadState
    }

    private static func name(of state: LoadState) -> String {
        switch state {
        case .fresh: "fresh"
        case .loaded: "loaded"
        case .recoveredFromBackup: "recovered_from_backup"
        case .corruptMovedAside: "corrupt_moved_aside"
        case .readOnlyNewerSchema: "read_only_newer_schema"
        }
    }

    // MARK: - Явное сохранение

    /// «Сохранить текущую раскладку»: профиль для нынешнего набора экранов рабочего стола (видеоповтор в него не входит). Если профиль
    /// с таким отпечатком уже есть — обновляется (имя и номер остаются), иначе создаётся новый. Новым экранам предлагаются места
    /// (`SlotNamer`): монитор с тем же именем, что у запомненного и сейчас не подключённого, получает его место (новый тройной монитор —
    /// снова «левая / средняя / правая»). Существующие записи реестра не меняются и не переименовываются: реестр общий для всех наборов,
    /// и прежний набор потерял бы свои окна.
    /// Второй вход с решением владельца «прятать», который macOS снова показала, в набор не входит, пока его оригинал на рабочем столе
    /// (`DuplicateHides.excludedKeys`): ни места, ни положения у него нет, и отпечаток — тот же, что при спрятанном.
    /// - Parameter connections: как подключён каждый экран (`DisplayConnections.classify`): из одноимённых соперников место получает
    ///   единственный подключённый напрямую; без них соперники получают номера.
    @discardableResult
    public func saveCurrent(
        name: String? = nil, snapshot: DisplaySnapshot, connections: [UInt32: DisplayConnection] = [:]
    ) throws -> DisplayProfile {
        try ensureWritable()
        let excluded = DuplicateHides.excludedKeys(in: snapshot, decisions: document.duplicates)
        let active = snapshot.active.filter { !excluded.contains($0.key) }
        guard !active.isEmpty else { throw StoreError.noDisplays }
        var updated = document

        // 1. Реестр мест.
        let resolutions = IdentityResolver.resolve(displays: active, assignments: updated.assignments, overrides: updated.overrides)
        var slotFor: [UInt32: SlotID] = [:]
        var needSlot: [ObservedDisplay] = []
        for (display, resolution) in zip(active, resolutions) {
            if let slot = resolution.slot { slotFor[display.runtimeID] = slot } else { needSlot.append(display) }
        }
        let ordinals = Ordinals.assign(active)
        // Экран уже записан в реестре, а места не получил — его место досталось другому подключённому монитору (одно место на двоих).
        // Вторая запись того же экрана сделала бы опознание неоднозначным навсегда: отказ, файл не трогаем.
        for display in needSlot {
            let ordinal = ordinals[display.runtimeID] ?? 0
            if let registered = updated.assignments.last(where: { $0.key == display.key && $0.ordinal == ordinal }) {
                throw StoreError.slotCollision(registered.slot)
            }
        }
        let proposals = SlotNamer.proposals(
            for: needSlot, taken: Set(slotFor.values), registry: updated.assignments, connections: connections)
        var newSlots = 0
        for display in needSlot {
            guard let proposed = proposals[display.runtimeID] else { continue }
            slotFor[display.runtimeID] = proposed
            updated.assignments.append(SlotAssignment(slot: proposed, key: display.key, ordinal: ordinals[display.runtimeID] ?? 0))
            newSlots += 1
        }

        // 2. Раскладка.
        let layouts = active.compactMap { display -> SlotLayout? in
            guard let slot = slotFor[display.runtimeID] else { return nil }
            return SlotLayout(
                slot: slot,
                key: display.key,
                ordinal: ordinals[display.runtimeID] ?? 0,
                origin: display.bounds.origin,
                mode: display.mode,
                isMain: display.runtimeID == snapshot.mainID
            )
        }.sorted { $0.slot < $1.slot }
        let fingerprint = DisplaySetFingerprint.make(for: active)

        // 3. Профиль.
        let profile: DisplayProfile
        if let index = updated.profiles.firstIndex(where: { $0.fingerprint == fingerprint }) {
            var existing = updated.profiles[index]
            existing.layouts = layouts
            existing.savedAt = now()
            if let name, !name.isEmpty { existing.name = name }
            updated.profiles[index] = existing
            profile = existing
        } else {
            let title = (name?.isEmpty == false) ? name! : "Набор: \(active.count) экр."
            profile = DisplayProfile(name: title, fingerprint: fingerprint, layouts: layouts, savedAt: now())
            updated.profiles.append(profile)
        }

        try persist(updated)
        sink.record(LogEvent("layout.saved", [
            "fp": .string(DisplaySetFingerprint.short(fingerprint)),
            "displays": .int(layouts.count),
            "new_slots": .int(newSlots),
        ], at: now()))
        return profile
    }

    public func rename(profile id: UUID, to name: String) throws {
        try ensureWritable()
        var updated = document
        guard let index = updated.profiles.firstIndex(where: { $0.id == id }) else { throw StoreError.unknownProfile }
        updated.profiles[index].name = name
        try persist(updated)
    }

    public func delete(profile id: UUID) throws {
        try ensureWritable()
        var updated = document
        guard updated.profiles.contains(where: { $0.id == id }) else { throw StoreError.unknownProfile }
        updated.profiles.removeAll { $0.id == id }
        try persist(updated)
        sink.record(LogEvent("layout.deleted", ["profiles": .int(updated.profiles.count)], at: now()))
    }

    /// Заменить раскладку набора (владелец выбрал экрану другое разрешение — и откат, если система его не приняла). Только если в
    /// файле сейчас та же раскладка, что прочитал вызывающий (`expected`, сравниваются экраны и их положения): правка, пришедшая между
    /// чтением и записью, не затирается (`StoreError.conflict`).
    public func replace(_ profile: DisplayProfile, expecting expected: DisplayProfile) throws {
        try ensureWritable()
        var updated = document
        guard let index = updated.profiles.firstIndex(where: { $0.id == expected.id }) else { throw StoreError.unknownProfile }
        let stored = updated.profiles[index]
        guard stored.fingerprint == expected.fingerprint, stored.layouts == expected.layouts, profile.id == expected.id else {
            throw StoreError.conflict
        }
        updated.profiles[index] = profile
        try persist(updated)
    }

    public func setAutoApply(_ enabled: Bool) throws {
        try ensureWritable()
        guard document.autoApply != enabled else { return }
        var updated = document
        updated.autoApply = enabled
        try persist(updated)
        sink.record(LogEvent("layout.auto_apply", ["on": .bool(enabled)], at: now()))
    }

    /// Ручная правка опознания близнецов.
    public func setOverride(_ override: DisplayOverride) throws {
        try ensureWritable()
        var updated = document
        updated.overrides.removeAll { $0.slot == override.slot }
        updated.overrides.append(override)
        try persist(updated)
    }

    /// Решение владельца о втором входе: одно на второй вход — новое заменяет прежнее (в том числе с другим оригиналом). В журнал —
    /// только метка решения, без имён мониторов.
    public func setDuplicateDecision(_ decision: DuplicateDecision) throws {
        try ensureWritable()
        var updated = document
        updated.duplicates.removeAll { $0.duplicate == decision.duplicate }
        updated.duplicates.append(decision)
        try persist(updated)
        sink.record(LogEvent("display.duplicate", ["decision": .string(decision.hide ? "hide" : "other")], at: now()))
    }

    // MARK: - Внутреннее

    private func ensureWritable() throws {
        ensureLoaded()
        if document.isReadOnly { throw StoreError.readOnly }
    }

    private func persist(_ updated: LayoutDocument) throws {
        // Файл прежней схемы прочитан по её правилам — записывается уже нынешняя: прежние сборки увидят «более новую версию» и не
        // перепишут файл без того, чего не знают (решения о вторых входах).
        var updated = updated
        updated.schemaVersion = LayoutDocument.currentSchema
        do {
            try store.save(updated)
        } catch {
            throw StoreError.io(String(describing: error))
        }
        document = updated
        loadState = loadState == .fresh ? .loaded : loadState
    }
}
