import AppIntents
import Foundation

/// Marks that the next time DashIQ is in front it should show the live cockpit.
enum ResumeCockpit {
    static let url = URL(string: "dashiq://live")!
    static let key = "dashiq.resumeCockpit"
    static let note = Notification.Name("dashiq.resumeCockpit")

    static func request() {
        UserDefaults.standard.set(true, forKey: key)
        NotificationCenter.default.post(name: note, object: nil)
    }

    static func consume() -> Bool {
        let pending = UserDefaults.standard.bool(forKey: key)
        if pending { UserDefaults.standard.set(false, forKey: key) }
        return pending
    }
}

/// Opens the live cockpit and the current offer. Used by Control Centre, Lock Screen, widgets and Shortcuts.
struct OpenCockpitIntent: AppIntent {
    static let title: LocalizedStringResource = "Open live offer"
    static let description = IntentDescription("Opens the live cockpit and the current offer.")
    static let supportedModes: IntentModes = .foreground
    static var isDiscoverable: Bool { true }
    func perform() async throws -> some IntentResult {
        ResumeCockpit.request()
        return .result()
    }
}
