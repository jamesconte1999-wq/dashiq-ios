import Foundation

/// The journal on disk. A save either fully succeeds or leaves the last good file untouched, and a failed save is
/// reported rather than swallowed. The previous good save is kept beside it for recovery.
public struct JournalFile: Sendable {
    public enum Load: Equatable, Sendable {
        case missing
        case loaded(Journal)
        /// `journal.json` was unreadable. The damaged bytes were kept in `kept`, and `journal` is the newest readable copy, if any.
        case recovered(Journal?, kept: String)
    }
    public struct SaveError: Error, Equatable, Sendable { public var reason: String }

    public let folder: URL
    private var files: FileManager { .default }
    public init(folder: URL) { self.folder = folder }
    public var main: URL { folder.appendingPathComponent("journal.json") }
    public var previous: URL { folder.appendingPathComponent("journal.previous.json") }

    public func load() -> Load {
        guard files.fileExists(atPath: main.path) else {
            // No current file. A previous save may still exist after an interrupted first write of a new install.
            return files.fileExists(atPath: previous.path) ? .recovered(decode(previous), kept: "") : .missing
        }
        if let journal = decode(main) { return .loaded(journal) }
        let kept = folder.appendingPathComponent("journal.damaged-\(Int(Date().timeIntervalSince1970)).json")
        try? files.moveItem(at: main, to: kept)
        return .recovered(decode(previous), kept: kept.lastPathComponent)
    }

    /// Writes `journal`. Throws if anything fails, and in that case `journal.json` still holds the last good save.
    public func save(_ journal: Journal, keepPrevious: Bool) throws {
        let data: Data
        do { data = try JSONEncoder().encode(journal) } catch { throw SaveError(reason: "The history could not be encoded: \(error.localizedDescription)") }
        // Never replace a readable file with something that does not read back.
        guard (try? JSONDecoder().decode(Journal.self, from: data)) != nil else { throw SaveError(reason: "The history did not read back after encoding.") }
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            if keepPrevious, decode(main) != nil {
                let copy = folder.appendingPathComponent("journal.previous.tmp")
                try? files.removeItem(at: copy)
                try files.copyItem(at: main, to: copy)
                if files.fileExists(atPath: previous.path) { _ = try files.replaceItemAt(previous, withItemAt: copy) } else { try files.moveItem(at: copy, to: previous) }
            }
            #if os(iOS)
            try data.write(to: main, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: main, options: [.atomic])
            #endif
        } catch { throw SaveError(reason: error.localizedDescription) }
    }

    private func decode(_ url: URL) -> Journal? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Journal.self, from: data)
    }
}
