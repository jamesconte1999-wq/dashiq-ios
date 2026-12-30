#if DEBUG
import SwiftUI

/// Xcode canvas previews of the real DashIQ screens.
/// Data comes from `Sample`, which is invented for screenshots and previews.
/// These previews do not start screen capture, and they are compiled out of Release.
@MainActor
enum PreviewData {
    /// Ephemeral store so preview data never touches the journal on disk.
    static func model(_ name: String) -> AppModel {
        let model = AppModel(store: Store(ephemeral: true))
        model.load(Sample.named(name))
        return model
    }
}

/// Hosts the real tab views. `RootView` always opens on Live, so other tabs are selected here.
private struct PreviewRoot: View {
    var appearance: ColorScheme
    @State private var model: AppModel
    @State private var tab: RootView.Tab

    init(sample: String, tab: RootView.Tab = .live, appearance: ColorScheme = .dark) {
        self.appearance = appearance
        _model = State(initialValue: PreviewData.model(sample))
        _tab = State(initialValue: tab)
    }

    var body: some View {
        TabView(selection: $tab) {
            SwiftUI.Tab("Live", systemImage: "map.fill", value: RootView.Tab.live) { CockpitView() }
            SwiftUI.Tab("Insights", systemImage: "chart.bar.fill", value: RootView.Tab.insights) { InsightsView() }
            SwiftUI.Tab("Ledger", systemImage: "list.bullet.rectangle.fill", value: RootView.Tab.ledger) { LedgerView() }
            SwiftUI.Tab("Setup", systemImage: "slider.horizontal.3", value: RootView.Tab.setup) { SetupView() }
        }
        .environment(model)
        .preferredColorScheme(appearance)
        .tint(Ink.lime)
    }
}

/// The installed app root, including URL handling and the shortcut alert.
private struct PreviewApp: View {
    var appearance: ColorScheme
    @State private var model: AppModel

    init(sample: String, appearance: ColorScheme = .dark) {
        self.appearance = appearance
        _model = State(initialValue: PreviewData.model(sample))
    }

    var body: some View {
        RootView()
            .environment(model)
            .preferredColorScheme(appearance)
            .tint(Ink.lime)
    }
}

#Preview("Ready · synthetic sample") { PreviewApp(sample: "ready") }
#Preview("Live waiting · synthetic sample") { PreviewApp(sample: "live") }
#Preview("Offer · synthetic sample") { PreviewApp(sample: "offer") }
#Preview("Compare · synthetic sample") { PreviewApp(sample: "compare") }
#Preview("Trip · synthetic sample") { PreviewApp(sample: "trip") }
#Preview("Insights · synthetic sample") { PreviewRoot(sample: "insights", tab: .insights) }
#Preview("Ledger · synthetic sample") { PreviewRoot(sample: "ledger", tab: .ledger) }
#Preview("Setup · synthetic sample") { PreviewRoot(sample: "setup", tab: .setup) }
#Preview("Offer · Sunlight · synthetic sample") { PreviewApp(sample: "offer", appearance: .light) }
#Preview("Live · Sunlight · synthetic sample") { PreviewApp(sample: "live", appearance: .light) }

#Preview("Offer card · synthetic sample") {
    PreviewOfferCard(sample: "offer")
}

#Preview("Manual check · synthetic sample") {
    PreviewSheet(sample: "ready") { ManualOffer() }
}

#Preview("Weather · synthetic sample") {
    PreviewSheet(sample: "live") { WeatherSheet() }
}

private struct PreviewOfferCard: View {
    @State private var model: AppModel
    init(sample: String) { _model = State(initialValue: PreviewData.model(sample)) }
    var body: some View {
        Deck(openManual: {}, openMode: {})
            .padding(18)
            .background(Ink.base)
            .environment(model)
            .preferredColorScheme(.dark)
            .tint(Ink.lime)
    }
}

private struct PreviewSheet<Content: View>: View {
    @State private var model: AppModel
    @ViewBuilder var content: Content
    init(sample: String, @ViewBuilder content: () -> Content) {
        _model = State(initialValue: PreviewData.model(sample))
        self.content = content()
    }
    var body: some View {
        content
            .environment(model)
            .preferredColorScheme(.dark)
            .tint(Ink.lime)
    }
}
#endif
