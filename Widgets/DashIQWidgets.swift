import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main struct DashIQWidgets: WidgetBundle {
    var body: some Widget { ShiftActivity(); OpenControl(); OfferWidget() }
}

struct OpenControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.dashiq.native.personal.open") { ControlWidgetButton(action: OpenCockpitIntent()) { Label("DashIQ", systemImage: "bolt.fill") } }
            .displayName("Return to DashIQ")
            .description("Opens the live cockpit and the current offer.")
    }
}

private extension ShiftAttributes.ContentState {
    var tint: Color {
        switch tone {
        case .good: Color(red: 0.78, green: 1, blue: 0.24)
        case .fair: Color(red: 1, green: 0.72, blue: 0.29)
        case .bad: Color(red: 1, green: 0.42, blue: 0.37)
        case .calm: Color(red: 0.78, green: 1, blue: 0.24)
        }
    }
    @ViewBuilder var clock: some View {
        if let until, until > .now { Text(timerInterval: .now...until, countsDown: true) } else { Text(since, style: .timer) }
    }
    var trailingFigure: String { phase == .waiting || phase == .paused ? earned : figure }
}

struct ShiftActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ShiftAttributes.self) { context in
            let s = context.state
            HStack(spacing: 14) {
                Image(systemName: s.symbol).font(.title3.bold()).foregroundStyle(.black).frame(width: 46, height: 46).background(s.tint, in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.headline).font(.headline).foregroundStyle(.white).lineLimit(1)
                    Text(s.detail).font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(2)
                    Text("Tap to return").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.55))
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(s.trailingFigure).font(.system(.title2, design: .rounded, weight: .heavy)).foregroundStyle(s.tint)
                    s.clock.font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.trailing).frame(maxWidth: 70, alignment: .trailing)
                }
            }
            .padding(16)
            .activityBackgroundTint(.black.opacity(0.85))
            .activitySystemActionForegroundColor(.white)
            .widgetURL(ResumeCockpit.url)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Image(systemName: s.symbol).font(.title2.bold()).foregroundStyle(s.tint).padding(.leading, 6) }
                DynamicIslandExpandedRegion(.trailing) { Text(s.figure).font(.system(.title2, design: .rounded, weight: .heavy)).foregroundStyle(s.tint) }
                DynamicIslandExpandedRegion(.center) { Text(s.headline).font(.headline).lineLimit(1) }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                            Text("Tap to return").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        s.clock.font(.subheadline.monospacedDigit()).multilineTextAlignment(.trailing).frame(maxWidth: 70, alignment: .trailing)
                    }
                }
            } compactLeading: { Image(systemName: s.symbol).foregroundStyle(s.tint) } compactTrailing: { Text(s.figure).font(.system(.body, design: .rounded, weight: .bold)).foregroundStyle(s.tint) }
            minimal: { Image(systemName: s.symbol).foregroundStyle(s.tint) }
            .keylineTint(s.tint)
            .widgetURL(ResumeCockpit.url)
        }
    }
}
