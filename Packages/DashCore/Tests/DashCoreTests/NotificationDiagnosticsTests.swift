import Foundation
import Testing
@testable import DashCore

@Suite struct NotificationDiagnosticsTests {
    let now = at("2026-12-30 18:30")

    func alert(_ title: String, _ body: String = "", platform: Platform = .doorDash, at time: Date? = nil) -> DriverAlert {
        DriverAlert(at: time ?? now, platform: platform, title: title, body: body)
    }

    @Test func defaultIsOffAndRecordsNothing() {
        #expect(Preferences().notificationDiagnostics == false)
        let a = alert("New Order", "Tap to view")
        #expect(NotificationDiagnostics.record(enabled: false, alert: a, title: "New Order", body: "Tap to view", captureTriggered: true) == nil)
        var j = Journal()
        NotificationDiagnostics.append(NotificationDiagnostics.record(enabled: false, alert: a, title: a.title, body: a.body, captureTriggered: true), to: &j)
        #expect(j.diagnostics.isEmpty)
    }

    @Test func recordsTitleBodyTimePlatformClassificationAndCapture() {
        let title = "New Order"
        let body = "Tap to view the details"
        let a = alert(title, body)
        let d = NotificationDiagnostics.record(enabled: true, alert: a, title: title, body: body, captureTriggered: AlertAdvice.shouldExpectOffer(a))!
        #expect(d.title == title)
        #expect(d.body == body)
        #expect(d.at == now)
        #expect(d.platform == .doorDash)
        #expect(d.kind == .offer)
        #expect(d.captureTriggered)
        #expect(!d.offerRecognised)
        #expect(d.recognitionLatency == nil)
        #expect(d.recognisedAt == nil)
    }

    @Test func exactBodyKeepsWordingBeyondTheStoredAlertLimit() {
        let extra = String(repeating: "x", count: 140)
        let body = "Please review this opportunity now. " + extra
        #expect(body.count > 160)
        let stored = alert("New Order", body)
        #expect(stored.body.count == 160)
        let d = NotificationDiagnostics.record(enabled: true, alert: stored, title: stored.title, body: body, captureTriggered: true)!
        #expect(d.body == body)
        #expect(d.body.count == body.count)
    }

    @Test func scrubsPhoneNumbersAndStreetAddresses() {
        let title = "Customer"
        let body = "Call 0412 345 678 at 12/45 Example Street please"
        let a = alert(title, body)
        let d = NotificationDiagnostics.record(enabled: true, alert: a, title: title, body: body, captureTriggered: false)!
        #expect(!d.body.contains("0412") && !d.body.contains("Example Street"))
        #expect(d.body.contains("[number]") && d.body.contains("[address]"))
        #expect(!d.title.contains("0412"))
    }

    @Test func unknownWordingStillStartsCapture() {
        let a = alert("Something new")
        #expect(a.kind == .other)
        #expect(AlertAdvice.shouldExpectOffer(a), "unknown wording must not lose an order")
        let d = NotificationDiagnostics.record(enabled: true, alert: a, title: a.title, body: a.body, captureTriggered: AlertAdvice.shouldExpectOffer(a))!
        #expect(d.kind == .other)
        #expect(d.captureTriggered)
        let noise = alert("Peak pay +$3")
        #expect(!AlertAdvice.shouldExpectOffer(noise))
        let skipped = NotificationDiagnostics.record(enabled: true, alert: noise, title: noise.title, body: noise.body, captureTriggered: AlertAdvice.shouldExpectOffer(noise))!
        #expect(!skipped.captureTriggered)
        #expect(skipped.kind == .promotion)
    }

    @Test func recordsRecognitionAndLatency() {
        var j = Journal()
        let a = alert("New Order")
        NotificationDiagnostics.append(NotificationDiagnostics.record(enabled: true, alert: a, title: a.title, body: a.body, captureTriggered: true), to: &j)
        let recognised = now.addingTimeInterval(4.5)
        NotificationDiagnostics.noteRecognition(in: &j, platform: .doorDash, at: recognised)
        #expect(j.diagnostics.count == 1)
        #expect(j.diagnostics[0].offerRecognised)
        #expect(j.diagnostics[0].recognisedAt == recognised)
        #expect(j.diagnostics[0].recognitionLatency == 4.5)
    }

    @Test func recognitionIgnoresADifferentPlatformAndALateOffer() {
        var j = Journal()
        let a = alert("New Order")
        NotificationDiagnostics.append(NotificationDiagnostics.record(enabled: true, alert: a, title: a.title, body: a.body, captureTriggered: true), to: &j)
        NotificationDiagnostics.noteRecognition(in: &j, platform: .uber, at: now.addingTimeInterval(3))
        #expect(!j.diagnostics[0].offerRecognised)
        NotificationDiagnostics.noteRecognition(in: &j, platform: .doorDash, at: now.addingTimeInterval(NotificationDiagnostics.window + 1))
        #expect(!j.diagnostics[0].offerRecognised)
        #expect(j.diagnostics[0].recognitionLatency == nil)
    }

    @Test func clearingRemovesDiagnosticsAndLeavesAlerts() {
        var j = Journal()
        let a = alert("New Order")
        j.alerts = [a]
        NotificationDiagnostics.append(NotificationDiagnostics.record(enabled: true, alert: a, title: a.title, body: a.body, captureTriggered: true), to: &j)
        #expect(j.diagnostics.count == 1)
        NotificationDiagnostics.clear(&j)
        #expect(j.diagnostics.isEmpty)
        #expect(j.alerts.count == 1)
        #expect(j.alerts[0].title == "New Order")
    }

    @Test func journalRoundTripKeepsDiagnosticsAndOldFilesStillLoad() throws {
        var j = Journal()
        let a = alert("Something new", "Call 0412 345 678")
        NotificationDiagnostics.append(NotificationDiagnostics.record(enabled: true, alert: a, title: "Something new", body: "Call 0412 345 678", captureTriggered: true), to: &j)
        NotificationDiagnostics.noteRecognition(in: &j, platform: .doorDash, at: now.addingTimeInterval(2))
        let again = try JSONDecoder().decode(Journal.self, from: JSONEncoder().encode(j))
        #expect(again.diagnostics.count == 1)
        #expect(again.diagnostics[0].kind == .other)
        #expect(again.diagnostics[0].captureTriggered)
        #expect(again.diagnostics[0].offerRecognised)
        #expect(again.diagnostics[0].recognitionLatency == 2)
        #expect(!again.diagnostics[0].body.contains("0412"))

        let old = try JSONDecoder().decode(Journal.self, from: Data(#"{"schema":4,"alerts":[]}"#.utf8))
        #expect(old.diagnostics.isEmpty)
        #expect(old.alerts.isEmpty)
    }

    @Test func oldPreferencesStayOff() throws {
        let p = try JSONDecoder().decode(Preferences.self, from: Data(#"{"speak":true}"#.utf8))
        #expect(p.notificationDiagnostics == false)
        var on = Preferences()
        on.notificationDiagnostics = true
        let again = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(on))
        #expect(again.notificationDiagnostics)
    }
}
