import SwiftUI
import PhotosUI
import AVFoundation

let lime = Color(red: 0.71, green: 0.96, blue: 0.38)
let ink = Color(red: 0.029, green: 0.036, blue: 0.047)
let panel = Color(red: 0.084, green: 0.098, blue: 0.115)
let sky = Color(red:0.43, green:0.82, blue:0.99)
func money(_ n: Double) -> String { n.formatted(.currency(code:"AUD").locale(Locale(identifier:"en_AU"))) }
func fmt(_ n: Double) -> String { n.formatted(.number.precision(.fractionLength(0...2))) }
func number(_ s: String) -> Double {
    guard let n = Double(s.replacingOccurrences(of:",",with:".")), n.isFinite, n >= 0, n <= 100000 else { return 0 }
    return n
}
func clock(_ seconds: Double) -> String {
    let m = max(0,Int(seconds/60))
    return "\(m / 60)h \(m % 60)m"
}
@main struct DashIQApp: App {
    var body: some Scene { WindowGroup { Dashboard().preferredColorScheme(.dark).tint(lime) } }
}

struct Ledger: Codable {
    var offers: [Offer] = []
    var start: Date?
    var sessions: [Session] = []
    var passes: [Pass] = []
    var expenses: [Expense] = []
    struct Expense: Codable { var date: Date; var amount: Double }
    struct Legacy: Codable { var offers: [Offer]; var start: Date? }
    static func load() -> Ledger {
        let d = UserDefaults.standard
        if let data = d.data(forKey:"dashiq.v3"), let value = try? JSONDecoder().decode(Self.self,from:data) { return value }
        if let data = d.data(forKey:"dashiq.snapshot"), let old = try? JSONDecoder().decode(Legacy.self,from:data) {
            return Ledger(offers:old.offers,start:old.start)
        }
        return Ledger()
    }
    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data,forKey:"dashiq.v3") }
    }
    func costs(_ from: Date, _ to: Date) -> Double {
        passes.filter { $0.start >= from && $0.start < to }.reduce(0) { $0 + $1.price }
        + expenses.filter { $0.date >= from && $0.date < to }.reduce(0) { $0 + $1.amount }
    }
    mutating func begin(_ now: Date, fee: Double) {
        guard start == nil else { return }
        start = now
        if fee > 0 && !passes.contains(where: { $0.active(now) }) { expenses.append(Expense(date:now,amount:fee)) }
    }
}
struct Dashboard: View {
    @Environment(\.scenePhase) var phase
    @StateObject var capture = DisplayCapture()
    @AppStorage("homeLayout") var layout = HomeLayout.focus
    @State var orders = 0
    @State var pickupStops = 0
    @State var checkDrops = false
    @State var platform = Platform.doorDash
    @AppStorage("legacyReturn") var legacyReturn = false
    @State var book = Ledger.load()
    @Environment(\.openURL) var openURL
    @State var shortcutHelp = false
    @State var replaceOnNextScan = false
    @State var tab = 0
    @State var confirmEnd = false
    @State var passSheet = false
    @State var editing: Offer?
    @State var deleting: Offer?
    @State var range = 0
    @State var pay = ""
    @State var km = ""
    @State var mins = ""
    @State var venue = ""
    @State var drops = 1
    @State var busy = false
    @State var review = false
    @State var demo = false
    @State var notice = ""
    @State var source: String?
    @State var selection: PhotosPickerItem?
    @State var speech = AVSpeechSynthesizer()
    @State var lastBackground: Date?
    @State var lastExplicitScan: Date?
    @State var queuedShortcutText: String?
    @State var rawPreview = ""
    @AppStorage("vehicle") var vehicle = "E-bike"
    @AppStorage("target") var target = 35.0
    @AppStorage("costBike") var costBike = 0.0
    @AppStorage("costCar") var costCar = 0.35
    @AppStorage("passCost") var passCost = 0.0
    @AppStorage("voice") var voice = false
    @AppStorage("dailyGoal") var dailyGoal = 200.0
    @AppStorage("bikeSpeed") var bikeSpeed = 18.0
    @AppStorage("carSpeed") var carSpeed = 25.0
    @AppStorage("pickupWait") var pickupWait = 5.0
    @AppStorage("extraDistance") var extraDistance = 0.20
    @AppStorage("minimumPayPerKM") var minimumPayPerKM = 1.50
    @AppStorage("priorDeliveries") var priorDeliveries = 0
    @AppStorage("area") var area = "Chatswood"
    @AppStorage("autoRead") var autoRead = false
    @AppStorage("reserve") var reserve = 0.0
    @AppStorage("promo") var promo = 0
    @AppStorage("promoStart") var promoStart = 0.0
    @AppStorage("seenAsset") var seenAsset = ""
    var bike: Bool { vehicle == "E-bike" }
    var pending: [Offer] { book.offers.filter { $0.accepted && !$0.completed } }
    var done: [Offer] { book.offers.filter { $0.completed } }
    func begin() { book.begin(Date(),fee:bike ? passCost : 0); book.save() }
    var body: some View {
        TabView(selection:$tab) {
            home.tabItem { Label("Home",systemImage:"bolt.fill") }.tag(0)
            analyse.tabItem { Label("Analyse",systemImage:"viewfinder") }.tag(1)
            insights.tabItem { Label("Insights",systemImage:"chart.bar.fill") }.tag(2)
            settings.tabItem { Label("Settings",systemImage:"slider.horizontal.3") }.tag(3)
        }
        .alert("Couldn’t open Shortcuts",isPresented:$shortcutHelp) {
            Button("OK") {}
        } message: { Text("Create a shortcut named Back to Dasher with Open App set to Dasher, or use the app switcher.") }
        .sheet(item:$editing) { offer in
            Finish(offer:offer) { value in
                if let i = book.offers.firstIndex(where: { $0.id == value.id }) { book.offers[i] = value; book.save() }
            }
        }
        .sheet(isPresented:$passSheet) {
            PassForm(existing:book.passes) { pass in
                book.passes.removeAll { $0.id == pass.id }
                book.passes.append(pass)
                book.expenses.removeAll { pass.active($0.date) }
                book.save()
            }
        }
        .alert("End shift?",isPresented:$confirmEnd) {
            Button("End shift") {
                if let start = book.start { book.sessions.append(Session(start:start,end:Date())) }
                capture.stop(); book.start = nil; book.save()
            }
            Button("Cancel",role:.cancel) {}
        } message: { Text("Your earnings and history will stay on this phone. Pending offers stay open.") }
        .alert("Delete this entry?",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } })) {
            Button("Delete", role:.destructive) { book.offers.removeAll { $0.id == deleting?.id }; book.save() }
            Button("Cancel", role:.cancel) {}
        }
        .onReceive(capture.detected) { reading in speakLive(reading) }
        .onChange(of:voice) { _, on in if !on { capture.mute(); speech.stopSpeaking(at:.immediate) } }
        .onOpenURL { url in
            guard url.scheme?.lowercased() == "dashiq" else { return }
            lastExplicitScan = Date()
            tab = 1
            guard let text = ShortcutOffer.text(from: url) else {
                if !busy { reset(); notice = "Invalid scan link. Check the DashIQ Scan shortcut in Settings." }
                return
            }
            if busy { queuedShortcutText = text } else { importShortcut(text) }
        }
        .onChange(of:busy) { _, reading in
            if !reading, let text = queuedShortcutText {
                queuedShortcutText = nil
                importShortcut(text)
            }
        }
        .onChange(of:selection) { _, item in
            if let item { Task { await choose(item) } }
        }
        .onChange(of:phase) { _, value in
            if value == .background { lastBackground = Date(); speech.stopSpeaking(at:.immediate) }
            if value == .active, let since = lastBackground {
                lastBackground = nil
                if !capture.active && autoRead && book.start != nil && !busy && editing == nil && !passSheet && tab != 3 {
                    Task {
                        for delay in [450, 650, 1000, 1500] {
                            try? await Task.sleep(for:.milliseconds(delay))
                            if capture.active || phase != .active || (lastExplicitScan.map { $0 >= since } ?? false) { break }
                            if await latest(since:since) { break }
                        }
                    }
                }
            }
        }
    }
}

struct Tile<Content: View>: View {
    var color: Color = panel
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment:.leading,spacing:14,content:content)
            .padding(17).frame(maxWidth:.infinity,alignment:.leading)
            .background(color,in:RoundedRectangle(cornerRadius:23,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:23).stroke(.white.opacity(0.07)))
    }
}
struct Action: View {
    var title: String
    var icon: String
    var primary = true
    var run: () -> Void
    init(_ title:String, _ icon:String, primary:Bool = true, run:@escaping () -> Void) {
        self.title = title; self.icon = icon; self.primary = primary; self.run = run
    }
    var body: some View {
        Button(action:run) {
            Label(title, systemImage:icon).font(.headline).minimumScaleFactor(0.72).lineLimit(1)
                .frame(maxWidth:.infinity,minHeight:53)
                .foregroundStyle(primary ? ink : Color.white)
                .background(primary ? lime : Color.white.opacity(0.09), in:RoundedRectangle(cornerRadius:17))
        }.buttonStyle(.plain).opacity(enabled ? 1 : 0.45)
    }
    @Environment(\.isEnabled) var enabled
}
func eyebrow(_ s:String) -> some View {
    Text(s.uppercased()).font(.caption.bold()).tracking(1.4).foregroundStyle(.secondary)
}
func stat(_ name:String,_ value:String,_ color:Color = .white) -> some View {
    VStack(alignment:.leading,spacing:5) {
        Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
        Text(value).font(.title3.bold().monospacedDigit()).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.55)
    }.frame(maxWidth:.infinity,alignment:.leading)
}
func page<C:View>(_ title:String, @ViewBuilder content:() -> C) -> some View {
    ScrollView {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                Image(systemName:"bolt.fill").foregroundStyle(lime)
                Text(title).font(.title.bold()).tracking(-0.8)
                Spacer()
                Text("DASHIQ").font(.caption2.bold()).tracking(2).foregroundStyle(.secondary)
            }.padding(.vertical,5)
            content()
        }.padding(.horizontal,17).padding(.vertical,14)
    }.scrollDismissesKeyboard(.immediately)
     .background(LinearGradient(colors:[Color(red:0.07,green:0.10,blue:0.085),ink,ink],startPoint:.topLeading,endPoint:.center).ignoresSafeArea())
     .toolbarBackground(ink,for:.tabBar).toolbarBackground(.visible,for:.tabBar)
}
