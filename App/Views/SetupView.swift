import DashCore
import SwiftUI
import UniformTypeIdentifiers

struct SetupView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("appearance") private var appearance = Appearance.dark
    @State private var pass: RidePass?
    @State private var picking: Pick?
    @State private var importing = false
    @State private var spotName = ""
    enum Pick: String, Identifiable { case home, spot, base; var id: String { rawValue } }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    NavigationLink { AutomationGuide() } label: { Label("Automatic app switching", systemImage: "arrow.left.arrow.right.square.fill") }
                    NavigationLink { CaptureHealth() } label: { Label("Screen reading", systemImage: "viewfinder") }
                    NavigationLink { NotificationDiagnosticsView() } label: { Label("Notification diagnostics", systemImage: "stethoscope") }
                }
                Section("Your standards") {
                    Stepper("Target: \(Format.dollars(model.preferences.target)) a trip hour", value: $model.preferences.target, in: 15...90)
                    Stepper("At least \(Format.money(model.preferences.minimumPerKM)) a km", value: $model.preferences.minimumPerKM, in: 0...6, step: 0.25)
                    Stepper("Daily goal: \(Format.dollars(model.preferences.dailyGoal))", value: $model.preferences.dailyGoal, in: 20...800, step: 10)
                    LabeledContent("An hour of waiting is worth", value: Format.money(model.worth)).foregroundStyle(Ink.soft)
                }
                Section { passes } header: { Text("Lime") } footer: { Text("Enter these from the Lime app. A pass is counted once, on the day it starts.") }
                Section("Riding") {
                    Stepper("Average speed: \(Int(model.preferences.speed)) km/h", value: $model.preferences.speed, in: 8...25)
                    Stepper("Usual restaurant wait: \(Int(model.preferences.pickupWait)) min", value: $model.preferences.pickupWait, in: 0...30)
                    Stepper("Cost: \(Format.money(model.preferences.costPerKM)) a km", value: $model.preferences.costPerKM, in: 0...2, step: 0.05)
                    if model.activePass == nil { Stepper("Other fee each shift: \(Format.money(model.preferences.shiftFee))", value: $model.preferences.shiftFee, in: 0...100, step: 1) }
                }
                Section { places } header: { Text("Places") } footer: { Text("Home stays encrypted on this phone and is left out of backups and exports.") }
                Section("Voice and alerts") {
                    Toggle("Speak recommendations", isOn: $model.preferences.speak)
                    Toggle("Say when a verdict changes", isOn: $model.preferences.speakUpdates).disabled(!model.preferences.speak)
                    Toggle("Ask when unsure what happened", isOn: $model.preferences.nudges)
                    Toggle("Dynamic Island and Lock Screen", isOn: $model.preferences.liveActivity)
                }
                Section { privacy } header: { Text("Location and network") } footer: { Text("Weather gets your position rounded to about 1 km. Restaurant search sends only the restaurant's name to Apple. Nothing else leaves this phone.") }
                Section("Appearance") { Picker("Theme", selection: $appearance) { ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue).tag($0) } } }
                Section("Extras") {
                    Stepper("Set aside \(Int(model.preferences.reservePercent))% for tax", value: $model.preferences.reservePercent, in: 0...50, step: 5)
                    Stepper("DoorDash drops before DashIQ: \(model.preferences.priorDrops)", value: $model.preferences.priorDrops, in: 0...5000)
                    Stepper("Promotion target: \(model.preferences.promoGoal) drops", value: $model.preferences.promoGoal, in: 0...200, step: 5)
                    if model.preferences.promoGoal > 0 { Button("Start counting from now") { model.preferences.promoStart = Date() } }
                }
                Section { data } header: { Text("Your data") } footer: { Text("Export before removing the app or changing the Apple Account that signs it. Offers, shifts and learned places are included.") }
                Section { LabeledContent("Version", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))") } footer: { Text("Not affiliated with DoorDash, Uber or Lime. Streets and restaurants © OpenStreetMap contributors, ODbL. Terrain © Geoscience Australia, CC BY 4.0.") }
            }
            .tint(Ink.lime).scrollContentBackground(.hidden).background(Ink.base).navigationTitle("Setup")
            .sheet(item: $pass) { PassEditor(pass: $0).presentationBackground(Ink.base) }
            .sheet(item: $picking) { pick in
                switch pick {
                case .home: PinPicker(title: "Home pin", start: model.home ?? model.me ?? .chatswood, note: "A nearby corner is fine. This stays on your phone, encrypted and out of backups.") { model.setHome($0) }
                case .base: PinPicker(title: "Home area", start: model.preferences.base ?? model.me ?? .chatswood, note: "Used by Stay local, and when GPS is off.") { p in model.preferences.base = p; model.preferences.baseName = model.gazetteer.suburb(at: p)?.name }
                case .spot: PinPicker(title: spotName, start: model.me ?? .chatswood, note: "DashIQ will compare this waiting spot with others.") { p in model.save(Spot(name: spotName, point: p)); spotName = "" }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { if case .success(let url) = $0 { model.restore(url) } }
        }
    }

    @ViewBuilder private var passes: some View {
        if let p = model.activePass {
            let o = PassOutlook(p, journal: model.journal, now: Date())
            HStack { Metric("ride minutes left", "\(o.minutesLeft)", tint: Ink.lime); Metric("time left", Format.clock(o.timeLeft)); Metric("to break even", o.toBreakEven > 0 ? Format.money(o.toBreakEven) : "Paid off") }
            ProgressView(value: Double(min(p.used, p.allowance)), total: Double(max(1, p.allowance))).tint(o.runsOut == nil ? Ink.lime : Ink.amber)
            if let out = o.runsOut { Label("Minutes may run out around \(out.formatted(.dateTime.weekday().hour())) at your current pace", systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(Ink.amber) }
            if let c = o.costPerDrop { LabeledContent("Pass cost per drop", value: Format.money(c)) }
            Button("Update minutes used") { pass = p }
        }
        Button(model.activePass == nil ? "Add a Lime pass" : "Add another pass") { pass = RidePass(start: Date(), price: 0, allowance: 0, used: 0, hours: 72) }
    }
    @ViewBuilder private var places: some View {
        Button(model.home == nil ? "Set home pin" : "Move home pin") { picking = .home }
        if model.home != nil { Button("Forget home", role: .destructive) { model.setHome(nil) } }
        Button { picking = .base } label: { LabeledContent("Stay local area", value: model.preferences.baseName ?? "Where you start") }
        ForEach(model.journal.spots) { s in Text(s.name).swipeActions { Button("Delete", role: .destructive) { model.delete(s) } } }
        HStack { TextField("New waiting spot", text: $spotName); Button("Place") { picking = .spot }.disabled(spotName.trimmingCharacters(in: .whitespaces).isEmpty) }
    }
    @ViewBuilder private var privacy: some View {
        @Bindable var model = model
        Toggle("Use location during shifts", isOn: $model.preferences.smartLocation)
        Toggle("Weather", isOn: $model.preferences.weather)
        Toggle("Look up unknown restaurants", isOn: $model.preferences.searchPlaces)
    }
    @ViewBuilder private var data: some View {
        ShareLink(items: model.exportFiles()) { Label("Export backup and spreadsheet", systemImage: "square.and.arrow.up") }
        Button { importing = true } label: { Label("Restore a backup", systemImage: "square.and.arrow.down") }
        LabeledContent("Offers", value: "\(model.journal.offers.count)")
        LabeledContent("Restaurants learned", value: "\(model.journal.places.count)")
    }
}

struct PassEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var pass: RidePass
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Minutes used") { TextField("0", value: $pass.used, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing) }
                    LabeledContent("Minutes included") { TextField("0", value: $pass.allowance, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing) }
                    LabeledContent("Price") { TextField("0", value: $pass.price, format: .currency(code: "AUD")).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                    DatePicker("Started", selection: $pass.start, in: ...Date())
                    Stepper("Lasts \(pass.hours) hours", value: $pass.hours, in: 1...744, step: pass.hours >= 24 ? 24 : 1)
                } footer: { Text("Ends \(pass.end.formatted(date: .abbreviated, time: .shortened))." + (overlaps ? " This overlaps another pass." : "")) }
                if model.journal.passes.contains(where: { $0.id == pass.id }) { Button("Delete pass", role: .destructive) { model.delete(pass); dismiss() } }
            }.scrollContentBackground(.hidden).background(Ink.base).navigationTitle("Lime pass").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { model.save(pass); dismiss() }.disabled(pass.price <= 0 || pass.allowance <= 0 || pass.used < 0 || overlaps) }
            }
        }
    }
    private var overlaps: Bool { model.journal.passes.contains { $0.id != pass.id && $0.start < pass.end && pass.start < $0.end } }
}

struct CaptureHealth: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Form {
            Section {
                LabeledContent("Status", value: status)
                LabeledContent("Last result", value: model.capture.lastSeen)
                LabeledContent("Frames read", value: "\(model.capture.framesRead)")
                LabeledContent("Frames skipped to save battery", value: "\(model.capture.framesSkipped)")
                LabeledContent("Last read took", value: "\(model.capture.latency) ms")
                if model.capture.isLive { Button("Turn off", role: .destructive) { model.capture.stop() } } else { Button("Turn on") { model.capture.start() } }
            } footer: { Text("Choose your entire screen in the iOS prompt. Frames are read on this phone and discarded at once. DashIQ ignores its own screen. Turn this off before opening private apps.") }
            Section("If an offer is missed") {
                Text("Hold the offer still for a second.")
                Text("Check that the prompt was set to the whole screen, not just DashIQ.")
                Text("Take a screenshot. Then use Check an offer by hand to see what DashIQ can read.")
            }
        }.scrollContentBackground(.hidden).background(Ink.base).navigationTitle("Screen reading").tint(Ink.lime)
    }
    private var status: String { switch model.capture.status { case .off: "Off"; case .asking: "Waiting for approval"; case .live: "Reading"; case .cooling: "Paused while the phone cools"; case .stopped(let why): why } }
}

struct AutomationGuide: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Form {
            Section {
                step(1, "In Shortcuts, tap +, then Automation, then Notification. Choose Dasher. Leave the filter empty until a collected title or message is confirmed on this phone.")
                step(2, "Add the DashIQ action Check driver notification. Set App to DoorDash. Fill Title and Message from the Notification variable.")
                step(3, "Add If. Condition: the result is true. Inside it, add Open App and choose Dasher.")
                step(4, "Repeat with Uber Driver once your account is approved.")
                Button("Open Shortcuts") { UIApplication.shared.open(URL(string: "shortcuts://")!) }
            } header: { Text("Going to the driver app") } footer: { Text("This replaces your current unfiltered automation. DashIQ classifies each Dasher alert on this phone. Promotions, customer messages and dash-status wording do not open Dasher or start offer capture. Wording DashIQ does not recognise still opens it, so an order is not lost. DoorDash calls these opportunities New Order, but the exact title and message on this phone are not confirmed yet. Do not paste a Shortcuts filter from sample text.") }
            Section {
                step(1, "In Shortcuts, tap +, then Automation, then App. Choose Dasher and Is Closed.")
                step(2, "Add the DashIQ action Return to DashIQ.")
            } header: { Text("Coming back by itself") } footer: { Text("DashIQ comes forward only if an offer appeared in the last three minutes and you are not on a delivery. You can always tap the Dynamic Island instead.") }
            Section {
                ForEach([Platform.doorDash, .uber], id: \.self) { p in
                    if let s = AlertAdvice.filterSuggestion(model.journal.alerts, platform: p) {
                        VStack(alignment: .leading, spacing: 4) { Text("\(p.rawValue): suggested \(s.field) filter").font(.subheadline); Text(s.text).font(.headline).textSelection(.enabled); Text("Seen \(s.count) times. Confirm this wording on your phone before pasting it into Shortcuts.").font(.caption).foregroundStyle(Ink.soft) }
                    }
                }
                if model.journal.alerts.isEmpty { Text("Nothing received yet. Once step 2 is set up, each driver notification appears here.").foregroundStyle(Ink.soft) }
                ForEach(model.journal.alerts.suffix(12).reversed()) { a in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack { Text(a.title.isEmpty ? "No title" : a.title).font(.subheadline.weight(.semibold)); Spacer(); Text(a.at, format: .dateTime.hour().minute()).font(.caption).foregroundStyle(Ink.soft) }
                        if !a.body.isEmpty { Text(a.body).font(.footnote).foregroundStyle(Ink.soft) }
                        Text("\(a.platform.rawValue) · treated as \(a.kind == .other ? "unknown" : a.kind.rawValue)").font(.caption).foregroundStyle(Ink.sky)
                    }
                }
            } header: { Text("What your driver apps really send") } footer: { Text("Phone numbers and street addresses are removed before saving.") }
            Section("Opening Dasher from DashIQ") { Text("DoorDash publishes no direct link. Make a shortcut named Back to Dasher with one Open App action set to Dasher. The Dasher button then works.") }
        }.scrollContentBackground(.hidden).background(Ink.base).navigationTitle("App switching").navigationBarTitleDisplayMode(.inline)
    }
    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) { Text("\(n)").font(.figure(15, .bold)).foregroundStyle(Ink.onLime).frame(width: 26, height: 26).background(Ink.lime, in: .circle); Text(text).font(.subheadline) }
    }
}

struct NotificationDiagnosticsView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle("Record notification diagnostics", isOn: $model.preferences.notificationDiagnostics)
            } footer: { Text("Off by default. When on, DashIQ keeps a local field-test log of each driver notification. Phone numbers and street addresses are removed. Customer details from offer cards are not stored. This does not change capture, app switching, or the Shortcuts filter.") }
            Section {
                if model.journal.diagnostics.isEmpty {
                    Text(model.preferences.notificationDiagnostics ? "Nothing recorded yet. Each driver notification will appear here." : "Turn recording on before the next shift if you want this log.").foregroundStyle(Ink.soft)
                }
                ForEach(model.journal.diagnostics.reversed()) { d in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack { Text(d.title.isEmpty ? "No title" : d.title).font(.subheadline.weight(.semibold)).textSelection(.enabled); Spacer(); Text(d.at, format: .dateTime.hour().minute().second()).font(.caption).foregroundStyle(Ink.soft) }
                        if !d.body.isEmpty { Text(d.body).font(.footnote).foregroundStyle(Ink.soft).textSelection(.enabled) }
                        Text("\(d.platform.rawValue) · treated as \(d.kind == .other ? "unknown" : d.kind.rawValue)").font(.caption).foregroundStyle(Ink.sky)
                        Text(d.captureTriggered ? "Capture started" : "Capture not started").font(.caption).foregroundStyle(Ink.soft)
                        if d.offerRecognised, let latency = d.recognitionLatency {
                            Text("Offer recognised after \(latencyText(latency))").font(.caption).foregroundStyle(Ink.lime)
                        } else {
                            Text("No matching offer recognised yet").font(.caption).foregroundStyle(Ink.soft)
                        }
                    }
                }
                if !model.journal.diagnostics.isEmpty {
                    Button("Clear diagnostics", role: .destructive) { model.clearNotificationDiagnostics() }
                }
            } header: { Text("Recorded notifications") } footer: { Text("Kept on this phone only. Clear the log after the field test.") }
        }.scrollContentBackground(.hidden).background(Ink.base).navigationTitle("Notification diagnostics").navigationBarTitleDisplayMode(.inline).tint(Ink.lime)
    }
    private func latencyText(_ seconds: TimeInterval) -> String {
        seconds < 10 ? String(format: "%.1f s", seconds) : "\(Int(seconds.rounded())) s"
    }
}
