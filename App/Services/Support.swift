import ActivityKit
import AVFoundation
import DashCore
import Foundation
import MapKit
import Observation
import UIKit
import UserNotifications

/// Spoken recommendations. Uses the system speech session, which the 0.3 builds proved works while another app is open.
@MainActor final class SpeechService {
    private let voice = AVSpeechSynthesizer()
    private lazy var speaker = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-AU" }.max { $0.quality.rawValue < $1.quality.rawValue }
        ?? AVSpeechSynthesisVoice(language: "en-AU")
    func say(_ text: String, urgent: Bool = false) {
        voice.usesApplicationAudioSession = false
        let line = AVSpeechUtterance(string: text)
        line.voice = speaker
        line.rate = AVSpeechUtteranceDefaultSpeechRate * 1.06
        if urgent { voice.stopSpeaking(at: .immediate) }
        voice.speak(line)
    }
    func stop() { voice.stopSpeaking(at: .immediate) }
}

@MainActor enum Haptics {
    static func verdict(_ v: Verdict) { UINotificationFeedbackGenerator().notificationOccurred(v >= .good ? .success : v == .close ? .warning : .error) }
    static func tap() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
}

/// Two free, keyless forecast services. The second is used only when the first fails.
@MainActor @Observable final class WeatherService {
    private(set) var sky: Sky?
    private(set) var failed = false
    private var loading = false
    func refresh(_ p: Point, force: Bool = false) async {
        if loading { return }
        if !force, let sky, Date().timeIntervalSince(sky.fetched) < 900, sky.point.km(to: p) < 3 { return }
        loading = true
        defer { loading = false }
        func fetch(_ url: URL) async throws -> Data {
            var r = URLRequest(url: url, timeoutInterval: 12)
            r.setValue("DashIQ/1.0 (personal e-bike companion; github.com/jamesconte1999-wq/dashiq-ios)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: r)
            guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false else { throw URLError(.badServerResponse) }
            return data
        }
        if let data = try? await fetch(SkyDecoder.openMeteoURL(p)), let s = try? SkyDecoder.openMeteo(data, at: p, now: Date()) { sky = s; failed = false; return }
        if let data = try? await fetch(SkyDecoder.metURL(p)), let s = try? SkyDecoder.metNorway(data, at: p, now: Date()) { sky = s; failed = false; return }
        failed = true
    }
    func show(_ s: Sky) { sky = s }
}

/// Finds restaurants missing from the bundled map. Sends only the restaurant's name and a search region to Apple.
actor PlaceSearch {
    private var tried: [String: ResolvedPlace?] = [:]
    func find(_ name: String, near p: Point) async -> ResolvedPlace? {
        let key = Names.key(name)
        if let known = tried[key] { return known }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = name
        request.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon), latitudinalMeters: 12000, longitudinalMeters: 12000)
        request.resultTypes = .pointOfInterest
        guard let items = try? await MKLocalSearch(request: request).start().mapItems else { return nil }
        let best = items.compactMap { item -> ResolvedPlace? in
            guard let title = item.name else { return nil }
            let c = item.location.coordinate, at = Point(lat: c.latitude, lon: c.longitude), score = Names.similarity(title, name)
            return score > 0.6 && at.km(to: p) < 9 ? ResolvedPlace(name: name, point: at, source: .search, score: score) : nil
        }.max { $0.score - $0.point.km(to: p) * 0.03 < $1.score - $1.point.km(to: p) * 0.03 }
        tried[key] = best
        return best
    }
}

/// Lock Screen and Dynamic Island. Tapping either is the fastest way back to DashIQ from a driver app.
/// The activity stays up while a shift is running, including mid-delivery and after DashIQ backgrounds.
@MainActor final class ActivityService {
    private var activity: Activity<ShiftAttributes>?
    private var last: ShiftAttributes.ContentState?
    private var lastPush = Date.distantPast
    func update(_ state: ShiftAttributes.ContentState, started: Date, enabled: Bool) {
        guard enabled, ActivityAuthorizationInfo().areActivitiesEnabled else { end(); return }
        if activity == nil {
            activity = Activity<ShiftAttributes>.activities.first { $0.activityState == .active || $0.activityState == .stale }
        }
        let hold: TimeInterval = [.trip, .offer, .question].contains(state.phase) ? 8 * 3600 : 30 * 60
        let unchanged = state == last
        if unchanged, activity != nil, Date().timeIntervalSince(lastPush) < 45 { return }
        last = state
        lastPush = Date()
        let score: Double = state.phase == .offer ? 100 : state.phase == .trip ? 90 : 50
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(hold), relevanceScore: score)
        if let activity {
            nonisolated(unsafe) let current = activity
            Task { await current.update(content) }
        } else if UIApplication.shared.applicationState == .active {
            activity = try? Activity.request(attributes: ShiftAttributes(started: started), content: content)
        }
    }
    func end() {
        last = nil
        lastPush = .distantPast
        activity = nil
        Task { for a in Activity<ShiftAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) } }
    }
}

/// Questions that can be answered without leaving the driver app.
@MainActor final class PromptService: NSObject, UNUserNotificationCenterDelegate {
    var onAnswer: ((UUID, String) -> Void)?
    private let centre = UNUserNotificationCenter.current()
    func prepare() {
        centre.delegate = self
        func action(_ id: String, _ title: String) -> UNNotificationAction { UNNotificationAction(identifier: id, title: title, options: []) }
        centre.setNotificationCategories([
            UNNotificationCategory(identifier: "accepted", actions: [action("yes", "Yes, accepted"), action("no", "No, declined")], intentIdentifiers: []),
            UNNotificationCategory(identifier: "completed", actions: [action("done", "Delivered"), action("not", "Not yet")], intentIdentifiers: []),
        ])
    }
    func authorise() { centre.requestAuthorization(options: [.alert, .sound]) { _, _ in } }
    func ask(_ question: Lifecycle.Question, offer: Offer) {
        guard UIApplication.shared.applicationState != .active else { return }
        let c = UNMutableNotificationContent()
        c.title = question == .accepted ? "Did you accept \(Format.money(offer.offered))?" : "Delivered?"
        c.body = offer.title
        c.categoryIdentifier = question.rawValue
        c.userInfo = ["offer": offer.id.uuidString]
        c.interruptionLevel = .active
        centre.add(UNNotificationRequest(identifier: "question", content: c, trigger: nil))
    }
    func clear() { centre.removeDeliveredNotifications(withIdentifiers: ["question"]) }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = (response.notification.request.content.userInfo["offer"] as? String).flatMap(UUID.init(uuidString:)), action = response.actionIdentifier
        if let id { await MainActor.run { onAnswer?(id, action) } }
    }
}

@MainActor enum DriverApps {
    /// Uber documents `uberdriver` in its iOS SDK. DoorDash publishes no link for Dasher, so a one-step shortcut opens it.
    static func open(_ platform: Platform, failed: @escaping () -> Void) {
        let shortcut = URL(string: "shortcuts://run-shortcut?name=" + (platform == .uber ? "Back%20to%20Uber" : "Back%20to%20Dasher"))!
        let first = platform == .uber ? URL(string: "uberdriver://")! : shortcut
        UIApplication.shared.open(first) { ok in
            if ok { return }
            if first == shortcut { failed() } else { UIApplication.shared.open(shortcut) { if !$0 { failed() } } }
        }
    }
    static func cycle(to p: Point, name: String) {
        let item = MKMapItem(location: CLLocation(latitude: p.lat, longitude: p.lon), address: nil)
        item.name = name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeCycling])
    }
}
