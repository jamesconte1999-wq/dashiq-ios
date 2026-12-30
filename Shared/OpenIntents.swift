import AppIntents

/// Opens the live map. Used by the Control Centre button and by Shortcuts.
struct OpenCockpitIntent: AppIntent {
    static let title: LocalizedStringResource = "Open DashIQ"
    static let description = IntentDescription("Opens the live map.")
    static let supportedModes: IntentModes = .foreground
    func perform() async throws -> some IntentResult { .result() }
}
