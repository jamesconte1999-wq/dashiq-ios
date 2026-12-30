import ActivityKit
import Foundation

/// What the Lock Screen and Dynamic Island show. Compiled into both the app and the widget extension.
struct ShiftAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable, Hashable { case waiting, offer, question, trip, paused }
        enum Tone: String, Codable, Hashable { case good, fair, bad, calm }
        var phase: Phase
        var tone: Tone
        var symbol: String
        var headline: String
        var detail: String
        /// Short figure for the compact island, such as "$34/h".
        var figure: String
        var earned: String
        /// Counts up while waiting or delivering, down while an offer is open.
        var since: Date
        var until: Date?
    }
    var started: Date
}
