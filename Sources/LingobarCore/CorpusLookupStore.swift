import Foundation

public final class CorpusLookupStore: @unchecked Sendable {
    private let fileURL: URL
    private let lock = NSLock()

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func load() throws -> [CorpusLookup] {
        lock.lock()
        defer { lock.unlock() }
        return try loadUnlocked()
    }

    @discardableResult
    public func append(_ lookup: CorpusLookup, retaining historyIDs: Set<UUID>? = nil) throws -> [CorpusLookup] {
        lock.lock()
        defer { lock.unlock() }

        let existing = try loadUnlocked()
        var updated = existing
        if !existing.contains(where: { $0.id == lookup.id }) {
            updated.append(lookup)
        }
        if let historyIDs {
            updated.removeAll { !historyIDs.contains($0.historyID) }
        }
        if updated != existing {
            try saveUnlocked(updated)
        }
        return updated
    }

    public func remove(historyID: UUID) throws {
        lock.lock()
        defer { lock.unlock() }

        let existing = try loadUnlocked()
        let updated = existing.filter { $0.historyID != historyID }
        if updated != existing {
            try saveUnlocked(updated)
        }
    }

    public func clear() throws {
        lock.lock()
        defer { lock.unlock() }

        try saveUnlocked([])
    }

    private func loadUnlocked() throws -> [CorpusLookup] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode([CorpusLookup].self, from: data)
    }

    private func saveUnlocked(_ lookups: [CorpusLookup]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try JSONEncoder().encode(lookups)
        try data.write(to: fileURL, options: .atomic)
    }
}
