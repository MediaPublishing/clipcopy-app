import Foundation
import CryptoKit
import CSQLite
import ClipCopyCore
import ClipCopyStorage

@MainActor final class StorageTests: LocalTestCase {
    private func temporaryURL(_ name: String = "history.sqlite") throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ClipCopyTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent(name)
    }
    func testEncryptedFolders() throws {
        let url = try temporaryURL(), key = SymmetricKey(size: .bits256)
        let clip = ClipEntry(text: "Folder test")
        var history = History(entries: [clip])
        expectTrue(history.toggleFavorite(id: clip.id))
        expectTrue(history.saveFolder(name: "First"))
        expectFalse(history.saveFolder(name: " first "))
        expectTrue(history.saveFolder(name: "Empty"))
        let folder = history.folders[0].id
        expectTrue(history.moveFavorite(clip.id, to: folder))
        expectTrue(history.saveFolder(id: folder, name: "PRIVATE-FOLDER-FIXTURE"))
        expectFalse(history.ingest(ClipEntry(text: clip.text)))
        do {
            let store = try EncryptedStore(url: url, key: key)
            try store.save(ArchiveState(entries: history.entries, settings: history.settings))
        }
        let saved = try EncryptedStore(url: url, key: key).load()
        for file in try FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil) {
            let bytes = try Data(contentsOf: file)
            expectNil(bytes.range(of: Data("PRIVATE-FOLDER-FIXTURE".utf8)))
        }
        var loaded = History(entries: saved.entries, settings: saved.settings)
        expectEqual(loaded.folders.count, 2)
        expectEqual(loaded.entries.first?.folderID, folder)
        expectTrue(loaded.removeFolder(folder))
        expectTrue(loaded.entries[0].isFavorite)
        expectNil(loaded.entries[0].folderID)
        expectFalse(loaded.moveFavorite(clip.id, to: folder))
        expectTrue(loaded.moveFavorite(clip.id, to: loaded.folders[0].id))
        expectTrue(loaded.toggleFavorite(id: clip.id))
        expectNil(loaded.entries[0].folderID)
    }
    func testLimitOnlyEvictsRegularClips() throws {
        let limit = ClipSettings(storeLimit: 1, displayLimit: 1)
        let a = ClipEntry(text: "A"), b = ClipEntry(text: "B")
        var history = History(entries: [a, b])
        expectTrue(history.toggleFavorite(id: a.id))
        expectTrue(history.toggleFavorite(id: b.id))
        history.ingest(ClipEntry(text: "First"))
        history.ingest(ClipEntry(text: "Second"))
        try history.updateSettings(limit)
        expectEqual(history.entries.map { $0.text }, ["Second", "A", "B"])
        history.ingest(ClipEntry(text: "Third"))
        expectEqual(history.entries.map { $0.text }, ["Third", "A", "B"])
        expectFalse(history.ingest(ClipEntry(text: "B")))
        expectEqual(history.regularCount, 1)
        let url = try temporaryURL(), key = SymmetricKey(size: .bits256)
        do {
            let store = try EncryptedStore(url: url, key: key)
            try store.save(ArchiveState(entries: history.entries, settings: limit))
        }
        let saved = try EncryptedStore(url: url, key: key).load()
        var restored = History(entries: saved.entries, settings: saved.settings)
        expectEqual(restored.entries, history.entries)
        expectTrue(restored.toggleFavorite(id: a.id))
        expectEqual(restored.entries.map { $0.text }, ["A", "B"])
        expectEqual(restored.regularCount, 1)
        expectTrue(restored.entries[1].isFavorite)
        restored.remove(id: b.id)
        expectEqual(restored.entries.map { $0.text }, ["A"])
    }
    func testFavoriteReopensAndSurvivesRecapture() throws {
        let url = try temporaryURL(), key = SymmetricKey(size: .bits256)
        let old = ClipEntry(text: "Synthetic only")
        let encoded = try JSONEncoder().encode(old)
        expectNil(encoded.range(of: Data("favorite".utf8)))
        var history = History(entries: [try JSONDecoder().decode(ClipEntry.self, from: encoded)])
        expectFalse(history.entries[0].isFavorite)
        expectTrue(history.toggleFavorite(id: old.id))
        history.ingest(ClipEntry(text: old.text))
        do {
            let store = try EncryptedStore(url: url, key: key)
            try store.save(ArchiveState(entries: history.entries))
        }
        let saved = try EncryptedStore(url: url, key: key).load()
        expectEqual(saved.entries.count, 1)
        expectEqual(saved.entries[0].id, old.id)
        expectTrue(saved.entries[0].isFavorite)
        history.removeAll()
        expectTrue(history.entries.isEmpty)
    }
    func testEncryptedArchiveReopensExactlyWithoutTTL() throws {
        let url = try temporaryURL(), key = SymmetricKey(size: .bits256)
        let entries = [ClipEntry(text: "CANARY-ONLY-SYNTHETIC-äöü", sourceName: "SYNTHETIC-APP", createdAt: Date(timeIntervalSince1970: 1)), ClipEntry(text: "CANARY-ONLY-SYNTHETIC-äöü")]
        let state = ArchiveState(entries: entries, settings: ClipSettings(excludedNames: ["Test-Ausnahme"]), importedAt: Date(timeIntervalSince1970: 12345))
        do { let store = try EncryptedStore(url: url, key: key); try store.save(state); expectEqual(try store.load(), state) }
        let reopened = try EncryptedStore(url: url, key: key)
        expectEqual(try reopened.load(), state)
        for file in try FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil) {
            let bytes = try Data(contentsOf: file)
            expectNil(bytes.range(of: Data("CANARY-ONLY-SYNTHETIC".utf8)))
            expectNil(bytes.range(of: Data("SYNTHETIC-APP".utf8)))
            expectNil(bytes.range(of: Data("Test-Ausnahme".utf8)))
        }
    }
    func testWrongKeyAndTamperFailWithoutReset() throws {
        let url = try temporaryURL(), key = SymmetricKey(size: .bits256)
        let state = ArchiveState(entries: [ClipEntry(text: "Fixture only")])
        do { let store = try EncryptedStore(url: url, key: key); try store.save(state) }
        do { let wrong = try EncryptedStore(url: url, key: SymmetricKey(size: .bits256)); expectThrows(try wrong.load()) }
        do { let correct = try EncryptedStore(url: url, key: key); expectEqual(try correct.load(), state) }
        try execute("UPDATE records SET payload=x'00' WHERE id != '__header'", url)
        let damaged = try EncryptedStore(url: url, key: key)
        expectThrows(try damaged.load())
    }
    func testFailedTransactionPreservesConfirmedState() throws {
        let url = try temporaryURL(), store = try EncryptedStore(url: url, key: SymmetricKey(size: .bits256))
        let original = ArchiveState(entries: [ClipEntry(text: "Confirmed fixture")])
        try store.save(original)
        let id = UUID()
        expectThrows(try store.save(ArchiveState(entries: [ClipEntry(id: id,text: "A"),ClipEntry(id: id,text: "B")])))
        expectEqual(try store.load(), original)
    }
    func testDeletedCiphertextIsNotAcceptedAsCompleteHistory() throws {
        let url = try temporaryURL(), key = SymmetricKey(size: .bits256)
        let first = ClipEntry(text: "Synthetic first"), second = ClipEntry(text: "Synthetic second")
        do { let store = try EncryptedStore(url: url, key: key); try store.save(ArchiveState(entries: [first, second])) }
        try execute("DELETE FROM records WHERE id='" + first.id.uuidString + "'", url)
        let reopened = try EncryptedStore(url: url, key: key)
        expectThrows(try reopened.load())
    }
    private func execute(_ sql: String, _ url: URL) throws {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw StorageError.io }
        defer { sqlite3_close(db) }
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw StorageError.io }
    }
}
