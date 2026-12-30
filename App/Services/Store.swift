import DashCore
import Foundation

/// Reads and writes everything DashIQ keeps. Nothing here ever leaves the phone.
final class Store {
    struct State { var journal = Journal(); var preferences = Preferences(); var lifecycle = Lifecycle() }

    private let folder: URL
    private let queue = DispatchQueue(label: "dashiq.store", qos: .utility)
    private var pending: DispatchWorkItem?
    private let defaults: UserDefaults
    private(set) var note: String?

    /// `ephemeral` keeps sample data away from real records.
    init(ephemeral: Bool = false, defaults: UserDefaults = .standard) {
        let base = ephemeral ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = base.appendingPathComponent("DashIQ", isDirectory: true)
        self.defaults = defaults
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func file(_ name: String) -> URL { folder.appendingPathComponent(name) }
    private func read<T: Decodable>(_ name: String, _ type: T.Type) -> T? {
        (try? Data(contentsOf: file(name))).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    func load() -> State {
        var out = State()
        switch JournalFile(folder: folder).load() {
        case .loaded(let journal): out.journal = journal
        case .recovered(let journal?, let kept):
            out.journal = journal
            note = kept.isEmpty ? "Recovered your history from the previous save." : "The latest save could not be read, so the previous one was restored. The damaged file was kept as \(kept)."
        case .recovered(nil, let kept):
            // Nothing readable on disk. The old DashIQ data, if present, is better than an empty ledger.
            out.journal = importLegacy() ?? Journal()
            note = "Your saved history could not be read. The damaged file was kept as \(kept)." + (out.journal.offers.isEmpty ? "" : " Your DashIQ 0.3 history was imported again.")
        case .missing:
            if let old = importLegacy() { out.journal = old; note = "Imported your DashIQ 0.3 history." }
        }
        out.preferences = read("preferences.json", Preferences.self) ?? legacyPreferences()
        out.lifecycle = read("lifecycle.json", Lifecycle.self) ?? Lifecycle()
        // An accepted trip carried over from 0.3 has no lifecycle yet.
        if out.lifecycle.tripOffer == nil, let trip = out.journal.active { out.lifecycle.began(trip, at: trip.milestones.accepted ?? trip.date) }
        return out
    }

    private func importLegacy() -> Journal? {
        for key in ["dashiq.v3", "dashiq.snapshot"] {
            if let data = defaults.data(forKey: key), let journal = Migration.journal(fromLegacy: data) { return journal }
        }
        return nil
    }
    private func legacyPreferences() -> Preferences {
        var p = Preferences()
        func number(_ key: String) -> Double? { defaults.object(forKey: key) as? Double }
        func flag(_ key: String) -> Bool? { defaults.object(forKey: key) as? Bool }
        p.target = number("target") ?? p.target
        p.minimumPerKM = number("minimumPayPerKM") ?? p.minimumPerKM
        p.dailyGoal = number("dailyGoal") ?? p.dailyGoal
        p.speed = number("bikeSpeed") ?? p.speed
        p.pickupWait = number("pickupWait") ?? p.pickupWait
        p.costPerKM = number("costBike") ?? 0
        p.shiftFee = number("passCost") ?? 0
        p.reservePercent = number("reserve") ?? 0
        p.priorDrops = defaults.integer(forKey: "priorDeliveries")
        p.promoGoal = defaults.integer(forKey: "promo")
        if let start = number("promoStart"), start > 0 { p.promoStart = Date(timeIntervalSince1970: start) }
        p.speak = flag("voice") ?? true
        return p
    }

    /// Called on the main thread after every save attempt. Nil means the save succeeded.
    var onSaveResult: ((String?) -> Void)?
    private var lastPrevious = Date.distantPast
    private var unsaved: State?

    func save(_ state: State, now: Bool = false) {
        pending?.cancel()
        unsaved = state
        let work = DispatchWorkItem { [self] in write(state) }
        pending = work
        if now { queue.sync(execute: work) } else { queue.asyncAfter(deadline: .now() + 0.8, execute: work) }
    }
    /// Writes anything still waiting, for example when the app goes to the background.
    func flush() { if let unsaved { save(unsaved, now: true) } }

    private func write(_ state: State) {
        var failure: String?
        let keep = Date().timeIntervalSince(lastPrevious) > 600
        do {
            try JournalFile(folder: folder).save(state.journal, keepPrevious: keep)
            if keep { lastPrevious = Date() }
        } catch { failure = (error as? JournalFile.SaveError)?.reason ?? error.localizedDescription }
        let encoder = JSONEncoder()
        for (data, name) in [(try? encoder.encode(state.preferences), "preferences.json"), (try? encoder.encode(state.lifecycle), "lifecycle.json")] {
            do {
                guard let data else { throw CocoaError(.coderInvalidValue) }
                try data.write(to: file(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch { failure = failure ?? error.localizedDescription }
        }
        if failure == nil { unsaved = nil }
        let report = failure
        DispatchQueue.main.async { [self] in onSaveResult?(report) }
    }

    // MARK: Home pin. Same protected file as earlier versions, excluded from backups.

    private var homeFile: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ride-base.json") }
    func loadHome() -> Point? { (try? Data(contentsOf: homeFile)).flatMap { try? JSONDecoder().decode(Point.self, from: $0) } }
    func saveHome(_ point: Point?) throws {
        guard let point else {
            if FileManager.default.fileExists(atPath: homeFile.path) { try FileManager.default.removeItem(at: homeFile) }
            return
        }
        try FileManager.default.createDirectory(at: homeFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(point).write(to: homeFile, options: [.atomic, .completeFileProtection])
        var url = homeFile, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    // MARK: Backup

    func exportFiles(_ journal: Journal) throws -> [URL] {
        let stamp = Date().formatted(.iso8601.year().month().day())
        let json = FileManager.default.temporaryDirectory.appendingPathComponent("DashIQ-\(stamp).json")
        let csv = FileManager.default.temporaryDirectory.appendingPathComponent("DashIQ-\(stamp).csv")
        try JSONEncoder().encode(journal).write(to: json, options: .atomic)
        try Data(Export.csv(journal).utf8).write(to: csv, options: .atomic)
        return [json, csv]
    }
    func restore(from url: URL) throws -> Journal {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let journal = try JSONDecoder().decode(Journal.self, from: Data(contentsOf: url))
        guard !journal.offers.isEmpty || !journal.shifts.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return journal
    }
}
