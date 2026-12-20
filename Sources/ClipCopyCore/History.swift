import Foundation

public struct ClipEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var text: String
    public var sourceID: String?
    public var sourceName: String?
    public var createdAt: Date
    public var lastCapturedAt: Date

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
        self.entries = Array(entries.prefix(max(0, settings.storeLimit)))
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
        entries = Array(entries.prefix(settings.storeLimit))
        return true
    }

    public mutating func updateSettings(_ value: ClipSettings) throws {
        settings = try value.validated()
        entries = Array(entries.prefix(settings.storeLimit))
    }
    public func entry(id: UUID) -> ClipEntry? { entries.first { $0.id == id } }
    public mutating func remove(id: UUID) { entries.removeAll { $0.id == id } }
    public mutating func removeAll() { entries.removeAll() }

    public func visibleEntries(query: String) -> [ClipEntry] {
        if query.isEmpty { return Array(entries.prefix(settings.displayLimit)) }
        let search = ClipSearch(query)
        return entries.filter(search.matches)
    }
}

/// Parse the optional app filter once. Ordinary queries remain literal phrases.
private struct ClipSearch {
    private static let locale = Locale(identifier: "de_DE")
    private let app: String?
    private let phrase: String

    init(_ query: String) {
        if query.prefix(5).lowercased() == "text:", query.count > 5 {
            app = nil
            phrase = String(query.dropFirst(5))
            return
        }
        if query.prefix(4).lowercased() == "app:",
           let filter = Self.parseFilter(query.dropFirst(4)) {
            app = filter.app
            phrase = filter.phrase
            return
        }
        app = nil
        phrase = query
    }

    private static func parseFilter(_ value: Substring) -> (app: String, phrase: String)? {
        let name: Substring
        let remainder: Substring
        if value.first == "\"" {
            let quoted = value.dropFirst()
            guard let end = quoted.firstIndex(of: "\"") else { return nil }
            name = quoted[..<end]
            remainder = quoted[quoted.index(after: end)...]
            guard remainder.isEmpty || remainder.first?.isWhitespace == true else { return nil }
        } else {
            name = value.prefix { !$0.isWhitespace }
            remainder = value[name.endIndex...]
        }
        guard name.contains(where: { !$0.isWhitespace }) else { return nil }
        return (String(name), String(remainder.drop(while: { $0.isWhitespace })))
    }

    func matches(_ entry: ClipEntry) -> Bool {
        func contains(_ value: String?, _ needle: String) -> Bool {
            value?.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], locale: Self.locale) != nil
        }
        if let app, !contains(entry.sourceName, app) && !contains(entry.sourceID, app) { return false }
        return phrase.isEmpty || contains(entry.text, phrase)
    }
}
