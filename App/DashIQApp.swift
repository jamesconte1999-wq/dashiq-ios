import DashCore
import SwiftUI

@main struct DashIQApp: App {
    @State private var model = AppModel.shared
    @AppStorage("appearance") private var appearance = Appearance.dark
    var body: some Scene {
        WindowGroup { RootView().environment(model).preferredColorScheme(appearance.scheme).tint(Ink.lime) }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var tab = Tab.live
    @State private var incoming: Incoming?
    enum Tab: String { case live, insights, ledger, setup }
    struct Incoming: Identifiable { let id = UUID(); var text: String }

    var body: some View {
        @Bindable var model = model
        TabView(selection: $tab) {
            SwiftUI.Tab("Live", systemImage: "map.fill", value: Tab.live) { CockpitView() }
            SwiftUI.Tab("Insights", systemImage: "chart.bar.fill", value: Tab.insights) { InsightsView() }
            SwiftUI.Tab("Ledger", systemImage: "list.bullet.rectangle.fill", value: Tab.ledger) { LedgerView() }
            SwiftUI.Tab("Setup", systemImage: "slider.horizontal.3", value: Tab.setup) { SetupView() }
        }
        .onChange(of: phase, initial: true) { _, p in
            model.phase(p)
            if p == .active, ResumeCockpit.consume() { tab = .live }
        }
        .onReceive(NotificationCenter.default.publisher(for: ResumeCockpit.note)) { _ in tab = .live }
        .onOpenURL { url in
            guard url.scheme?.lowercased() == "dashiq" else { return }
            tab = .live
            if url.host?.lowercased() == "offer", let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "text" })?.value, text.utf8.count <= 16_000 { incoming = Incoming(text: text) }
        }
        .sheet(item: $incoming) { ManualOffer(incoming: $0.text).presentationBackground(Ink.base) }
        .alert("The driver app did not open", isPresented: $model.showShortcutHelp) { Button("OK") {} } message: { Text("Create a shortcut named Back to Dasher with one Open App action. Setup has the steps.") }
        #if DEBUG || targetEnvironment(simulator)
        .task { if let name = UserDefaults.standard.string(forKey: "sample") { model.load(Sample.named(name)); if let t = Tab(rawValue: name) { tab = t } } }
        #endif
    }
}
