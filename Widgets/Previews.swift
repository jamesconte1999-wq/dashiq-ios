#if DEBUG
import SwiftUI
import WidgetKit

/// Lock Screen and Dynamic Island previews with invented shift figures.
/// These do not prove Live Activities work on a phone.
private extension ShiftAttributes.ContentState {
    static let sampleWaiting = ShiftAttributes.ContentState(
        phase: .waiting, tone: .calm, symbol: "bicycle",
        headline: "Waiting for offers", detail: "42% chance of an offer in 10 min",
        figure: "$31/h", earned: "$41.55", since: Date().addingTimeInterval(-840), until: nil
    )
    static let sampleOffer = ShiftAttributes.ContentState(
        phase: .offer, tone: .good, symbol: "hand.thumbsup.fill",
        headline: "Take it", detail: "$14.75 · 4.4 km · 22 min",
        figure: "$36/h", earned: "$41.55", since: Date().addingTimeInterval(-9),
        until: Date().addingTimeInterval(32)
    )
    static let sampleTrip = ShiftAttributes.ContentState(
        phase: .trip, tone: .calm, symbol: "bicycle",
        headline: "Lane Cove Chinese Kitchen", detail: "To pickup · Tap to return",
        figure: "$14.75", earned: "$41.55", since: Date().addingTimeInterval(-380), until: nil
    )
}

#Preview("Island waiting · synthetic", as: .dynamicIsland(.compact), using: ShiftAttributes(started: Date().addingTimeInterval(-5040))) {
    ShiftActivity()
} contentStates: {
    ShiftAttributes.ContentState.sampleWaiting
}

#Preview("Island offer · synthetic", as: .dynamicIsland(.expanded), using: ShiftAttributes(started: Date().addingTimeInterval(-5040))) {
    ShiftActivity()
} contentStates: {
    ShiftAttributes.ContentState.sampleOffer
}

#Preview("Lock Screen trip · synthetic", as: .content, using: ShiftAttributes(started: Date().addingTimeInterval(-5040))) {
    ShiftActivity()
} contentStates: {
    ShiftAttributes.ContentState.sampleTrip
}
#endif
