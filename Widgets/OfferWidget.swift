import AppIntents
import SwiftUI
import WidgetKit

struct OfferEntry: TimelineEntry {
    var date: Date
    var snapshot: OfferSnapshot
}

struct OfferProvider: TimelineProvider {
    func placeholder(in context: Context) -> OfferEntry { OfferEntry(date: .now, snapshot: .unavailable) }
    func getSnapshot(in context: Context, completion: @escaping (OfferEntry) -> Void) {
        completion(OfferEntry(date: .now, snapshot: context.isPreview ? .preview : OfferSnapshotStore.load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<OfferEntry>) -> Void) {
        let snap = OfferSnapshotStore.load()
        let next = Date().addingTimeInterval(snap.onShift ? 60 : 900)
        completion(Timeline(entries: [OfferEntry(date: .now, snapshot: snap)], policy: .after(next)))
    }
}

private extension OfferSnapshot {
    static let preview = OfferSnapshot(
        updated: Date(), onShift: true, paused: false, phase: "offer",
        headline: "Take it", detail: "Sample Kitchen", figure: "$36/h",
        merchant: "Sample Kitchen", pay: "$14.75", verdict: "Take it", hourly: "$36/h",
        stage: nil, earned: "$41.55", shared: true
    )
    var tint: Color {
        switch phase {
        case "offer": verdict == "Skip" ? Color(red: 1, green: 0.42, blue: 0.37) : verdict == "Borderline" ? Color(red: 1, green: 0.72, blue: 0.29) : Color(red: 0.78, green: 1, blue: 0.24)
        default: Color(red: 0.78, green: 1, blue: 0.24)
        }
    }
    var primary: String {
        if let pay, liveOffer { return pay }
        if !figure.isEmpty { return figure }
        return earned.isEmpty ? "DashIQ" : earned
    }
    var secondary: String {
        if let merchant, !merchant.isEmpty { return merchant }
        return detail.isEmpty ? headline : detail
    }
}

struct OfferWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: OfferSnapshot.widgetKind, provider: OfferProvider()) { entry in
            OfferWidgetView(entry: entry)
        }
        .configurationDisplayName("DashIQ offer")
        .description("Shows the current offer or shift, and opens DashIQ with one tap.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

struct OfferWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: OfferEntry
    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryRectangular: rectangular
            case .systemMedium: medium
            default: small
            }
        }
        .widgetURL(ResumeCockpit.url)
        .containerBackground(for: .widget) {
            family == .systemSmall || family == .systemMedium ? Color.black : Color.clear
        }
    }

    private var snap: OfferSnapshot { entry.snapshot }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: snap.liveOffer ? "bolt.fill" : "bicycle").foregroundStyle(snap.tint)
                Spacer()
                Text(snap.phase == "offer" ? (snap.hourly ?? snap.figure) : snap.figure)
                    .font(.system(.caption, design: .rounded, weight: .bold)).foregroundStyle(snap.tint)
            }
            Text(snap.primary).font(.system(.title, design: .rounded, weight: .heavy)).foregroundStyle(.white).minimumScaleFactor(0.6).lineLimit(1)
            Text(snap.verdict ?? snap.stage ?? snap.headline).font(.subheadline.weight(.semibold)).foregroundStyle(snap.tint).lineLimit(1)
            Text(snap.secondary).font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(2)
            Spacer(minLength: 0)
            Text("Tap to return").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.55))
        }
        .padding(4)
    }

    private var medium: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(snap.headline).font(.headline).foregroundStyle(.white).lineLimit(1)
                Text(snap.secondary).font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(2)
                if let stage = snap.stage { Text(stage).font(.caption.weight(.semibold)).foregroundStyle(snap.tint) }
                Spacer(minLength: 0)
                Text("Tap to return").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.55))
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 4) {
                Text(snap.primary).font(.system(.title, design: .rounded, weight: .heavy)).foregroundStyle(snap.tint).minimumScaleFactor(0.6).lineLimit(1)
                if let hourly = snap.hourly, snap.phase == "offer" {
                    Text(hourly).font(.subheadline.weight(.bold)).foregroundStyle(.white)
                } else if !snap.earned.isEmpty {
                    Text(snap.earned).font(.subheadline).foregroundStyle(.white.opacity(0.75))
                }
                if let verdict = snap.verdict { Text(verdict).font(.caption.weight(.semibold)).foregroundStyle(snap.tint) }
            }
        }
        .padding(4)
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 1) {
                Image(systemName: snap.liveOffer ? "bolt.fill" : "bicycle").font(.caption.bold())
                Text(snap.phase == "offer" ? (snap.hourly ?? snap.primary) : snap.primary)
                    .font(.system(.caption2, design: .rounded, weight: .heavy)).minimumScaleFactor(0.5).lineLimit(1)
            }
        }
        .widgetAccentable()
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(snap.verdict ?? snap.stage ?? snap.headline).font(.headline).lineLimit(1)
                Spacer(minLength: 4)
                Text(snap.primary).font(.system(.headline, design: .rounded, weight: .heavy)).widgetAccentable()
            }
            Text(snap.secondary).font(.caption).lineLimit(1)
            Text("Tap to return").font(.caption2).foregroundStyle(.secondary)
        }
        .widgetAccentable()
    }
}
