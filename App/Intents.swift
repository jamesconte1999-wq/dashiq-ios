import AppIntents
import DashCore

enum DriverApp: String, AppEnum {
    case doorDash, uber
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Driver app"
    static let caseDisplayRepresentations: [DriverApp: DisplayRepresentation] = [.doorDash: "DoorDash", .uber: "Uber Eats"]
    var platform: Platform { self == .uber ? .uber : .doorDash }
}

/// Runs in the background from a notification automation. The result decides whether Shortcuts opens the driver app.
struct CheckNotificationIntent: AppIntent {
    static let title: LocalizedStringResource = "Check driver notification"
    static let description = IntentDescription("Returns true when a driver app should be opened: you are on shift, and it is not a promotion.")
    static let supportedModes: IntentModes = .background
    @Parameter(title: "App", default: .doorDash) var app: DriverApp
    @Parameter(title: "Title", default: "") var heading: String
    @Parameter(title: "Message", default: "") var message: String
    static var parameterSummary: some ParameterSummary { Summary("Check \(\.$app) notification with \(\.$heading) and \(\.$message)") }
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        .result(value: AppModel.shared.alert(app.platform, title: heading, body: message))
    }
}

/// Runs when a driver app closes. Comes forward only while waiting, so it never interrupts navigation.
struct ReturnIntent: AppIntent {
    static let title: LocalizedStringResource = "Return to DashIQ"
    static let description = IntentDescription("Opens DashIQ after you have dealt with an offer. Does nothing during a delivery or off shift.")
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    @MainActor func perform() async throws -> some IntentResult {
        AppModel.shared.leftDriverApp()
        guard AppModel.shared.shouldReturn, systemContext.currentMode.canContinueInForeground else { return .result() }
        ResumeCockpit.request()
        try? await continueInForeground(alwaysConfirm: false)
        return .result()
    }
}

struct StartShiftIntent: AppIntent {
    static let title: LocalizedStringResource = "Start shift"
    static let description = IntentDescription("Opens DashIQ, starts your shift and asks for screen reading.")
    static let supportedModes: IntentModes = .foreground
    @MainActor func perform() async throws -> some IntentResult { AppModel.shared.startShift(); return .result() }
}
struct EndShiftIntent: AppIntent {
    static let title: LocalizedStringResource = "End shift"
    static let supportedModes: IntentModes = .background
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let total = AppModel.shared.shiftSummary?.gross ?? 0
        AppModel.shared.endShift()
        return .result(dialog: "Shift ended. \(Format.money(total)) earned.")
    }
}
struct OnShiftIntent: AppIntent {
    static let title: LocalizedStringResource = "Is a shift running?"
    static let supportedModes: IntentModes = .background
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Bool> { .result(value: AppModel.shared.onShift && !AppModel.shared.isPaused) }
}

/// Lets a Focus keep DashIQ reachable. It does not change shift behaviour.
struct DashIQFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "DashIQ"
    static let description = IntentDescription("Keeps Return to DashIQ available from this Focus.")
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "DashIQ") }
    func perform() async throws -> some IntentResult { .result() }
}

struct DashIQShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartShiftIntent(), phrases: ["Start my \(.applicationName) shift", "Start a shift in \(.applicationName)"], shortTitle: "Start shift", systemImageName: "play.fill")
        AppShortcut(intent: EndShiftIntent(), phrases: ["End my \(.applicationName) shift"], shortTitle: "End shift", systemImageName: "stop.fill")
        AppShortcut(intent: OpenCockpitIntent(), phrases: ["Open \(.applicationName)", "Return to \(.applicationName)", "Open the live offer in \(.applicationName)"], shortTitle: "Return to DashIQ", systemImageName: "arrow.uturn.backward")
    }
}
