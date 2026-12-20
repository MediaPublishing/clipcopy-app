import Foundation

public struct ClipEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var text: String
    public var sourceID: String?
    public var sourceName: String?
    public var createdAt: Date
    public var lastCapturedAt: Date
    // Missing in pre-0.1.4 encrypted records.
    fileprivate var favorite: Bool?
    public var isFavorite: Bool { favorite == true }

    public init(id: UUID = UUID(), text: String, sourceID: String? = nil, sourceName: String? = nil,
                createdAt: Date = Date(), lastCapturedAt: Date? = nil) {
        self.id = id; self.text = text; self.sourceID = sourceID; self.sourceName = sourceName
        self.createdAt = createdAt; self.lastCapturedAt = lastCapturedAt ?? createdAt
    }
}

public enum SettingsError: Error { case invalidLimit }

public struct ClipSettings: Codable, Equatable, Sendable {
    public var storeLimit: Int
    public var displayLimit: Int
    public var excludedBundleIDs: [String]
    public var excludedNames: [String]
    public var recordingEnabled: Bool

    public init(storeLimit: Int = 1000, displayLimit: Int = 1000, excludedBundleIDs: [String] = [],
                excludedNames: [String] = [], recordingEnabled: Bool = false) {
        self.storeLimit = storeLimit; self.displayLimit = displayLimit
        self.excludedBundleIDs = excludedBundleIDs; self.excludedNames = excludedNames
        self.recordingEnabled = recordingEnabled
    }

    @discardableResult public func validated() throws -> Self {
        guard storeLimit > 0, displayLimit > 0, displayLimit <= storeLimit else { throw SettingsError.invalidLimit }
        return self
    }
}

public struct History: Sendable {
    public private(set) var entries: [ClipEntry]
    public private(set) var settings: ClipSettings

    /// Import and restore preserve duplicates and source order.
    public init(entries: [ClipEntry] = [], settings: ClipSettings = ClipSettings()) {
        self.settings = settings
        self.entries = entries
        trimHistory()
    }

    public var regularCount: Int { entries.lazy.filter { !$0.isFavorite }.count }

    private mutating func trimHistory() {
        guard entries.count > settings.storeLimit else { return }
        var remaining = max(0, settings.storeLimit)
        entries.removeAll { entry in
            if entry.isFavorite { return false }
            guard remaining > 0 else { return true }
            remaining -= 1
            return false
        }
    }

    @discardableResult public mutating func ingest(_ entry: ClipEntry) -> Bool {
        guard !entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if let i = entries.firstIndex(where: { $0.text.utf8.elementsEqual(entry.text.utf8) }) {
            var existing = entries.remove(at: i)
            existing.lastCapturedAt = entry.lastCapturedAt
            existing.sourceID = entry.sourceID; existing.sourceName = entry.sourceName
            entries.insert(existing, at: 0)
            return false
        }
        entries.insert(entry, at: 0)
        trimHistory()
        return true
    }

    public mutating func toggleFavorite(id: UUID) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return false }
        if entries[index].isFavorite {
            var restored = entries.remove(at: index)
            restored.favorite = nil
            entries.insert(restored, at: 0)
            trimHistory()
        } else {
            entries[index].favorite = true
        }
        return true
    }

    public mutating func updateSettings(_ value: ClipSettings) throws {
        settings = try value.validated()
        trimHistory()
    }
    public func entry(id: UUID) -> ClipEntry? { entries.first { $0.id == id } }
    public mutating func remove(id: UUID) { entries.removeAll { $0.id == id } }
    public mutating func removeAll() { entries.removeAll() }

    public func visibleEntries(query: String) -> [ClipEntry] {
        if query.isEmpty { return Array(entries.prefix(settings.displayLimit)) }
        return entries.filter { $0.text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "de_DE")) != nil }
    }
}
