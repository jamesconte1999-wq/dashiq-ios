import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Small, preformatted view of the current shift. Written by the app, read by the widgets.
/// No home pin, suburb, customer address or screenshot is stored here.
struct OfferSnapshot: Codable, Hashable {
    static let widgetKind = "com.dashiq.native.personal.offer"

    var updated: Date
    var onShift: Bool
    var paused: Bool
    var phase: String
    var headline: String
    var detail: String
    var figure: String
    var merchant: String?
    var pay: String?
    var verdict: String?
    var hourly: String?
    var stage: String?
    var earned: String
    /// False when the widget could not read a shared container.
    var shared: Bool

    var liveOffer: Bool { phase == "offer" || phase == "trip" || phase == "question" }

    static let unavailable = OfferSnapshot(
        updated: .distantPast, onShift: false, paused: false, phase: "idle",
        headline: "DashIQ", detail: "Tap to return", figure: "Open",
        merchant: nil, pay: nil, verdict: nil, hourly: nil, stage: nil, earned: "", shared: false
    )

    static let offShift = OfferSnapshot(
        updated: Date(), onShift: false, paused: false, phase: "idle",
        headline: "Off shift", detail: "Tap to open DashIQ", figure: "Ready",
        merchant: nil, pay: nil, verdict: nil, hourly: nil, stage: nil, earned: "", shared: true
    )
}

/// App Group used when the signature actually grants one. iLoader may remap the name.
enum OfferSnapshotStore {
    static let fileName = "offer-snapshot.json"
    static let preferredGroup = "group.com.dashiq.native.personal"

    static var groupID: String? {
        var candidates: [String] = []
        if let alt = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] { candidates.append(contentsOf: alt) }
        candidates.append(preferredGroup)
        if let id = Bundle.main.bundleIdentifier {
            candidates.append("group.\(id)")
            if id.hasSuffix(".widgets") { candidates.append("group.\(String(id.dropLast(8)))") }
        }
        var seen = Set<String>()
        return candidates.first { seen.insert($0).inserted && FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) != nil }
    }

    static var folder: URL? {
        groupID.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
    }

    static var sharingWorks: Bool { folder != nil }

    static func save(_ snapshot: OfferSnapshot) {
        guard let folder else { return }
        var copy = snapshot
        copy.shared = true
        copy.updated = Date()
        let url = folder.appendingPathComponent(fileName)
        guard let data = try? JSONEncoder().encode(copy) else { return }
        try? data.write(to: url, options: .atomic)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: OfferSnapshot.widgetKind)
        #endif
    }

    static func load() -> OfferSnapshot {
        guard let folder,
              let data = try? Data(contentsOf: folder.appendingPathComponent(fileName)),
              let snap = try? JSONDecoder().decode(OfferSnapshot.self, from: data)
        else { return .unavailable }
        if Date().timeIntervalSince(snap.updated) > 12 * 3600 { return .unavailable }
        return snap
    }
}
