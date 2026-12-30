import SwiftUI
import PhotosUI
import Photos
import Vision
import UIKit
import AVFoundation
import ImageIO
import Charts

private let lime = Color(red: 0.71, green: 0.96, blue: 0.38)
private let ink = Color(red: 0.045, green: 0.055, blue: 0.075)
private let panel = Color(red: 0.085, green: 0.10, blue: 0.13)
private func money(_ n: Double) -> String { n.formatted(.currency(code: "AUD").locale(Locale(identifier: "en_AU"))) }

@main struct DashIQApp: App {
    var body: some Scene { WindowGroup { Dashboard().preferredColorScheme(.dark) } }
}

@MainActor final class Store: ObservableObject {
    @Published var offers: [Offer] = [] { didSet { persist() } }
    @Published var shiftStart: Date? { didSet { persist() } }
    private struct Snapshot: Codable { var offers: [Offer]; var start: Date? }
    init() {
        if let data = UserDefaults.standard.data(forKey: "dashiq.snapshot"), let saved = try? JSONDecoder().decode(Snapshot.self, from: data) { offers = saved.offers; shiftStart = saved.start }
    }
    private func persist() { if let data = try? JSONEncoder().encode(Snapshot(offers: offers, start: shiftStart)) { UserDefaults.standard.set(data, forKey: "dashiq.snapshot") } }
}

struct Dashboard: View {
    @StateObject private var store = Store()
    @AppStorage("vehicle") private var vehicle = "E-bike"
    @AppStorage("target") private var target = 35.0
    @AppStorage("costBike") private var costBike = 0.0
    @AppStorage("costCar") private var costCar = 0.35
    @AppStorage("passCost") private var passCost = 0.0
    @AppStorage("voice") private var voice = false
    @AppStorage("dailyGoal") private var dailyGoal = 200.0
    @AppStorage("bikeSpeed") private var bikeSpeed = 18.0
    @AppStorage("carSpeed") private var carSpeed = 25.0
    @AppStorage("pickupWait") private var pickupWait = 5.0
    @AppStorage("extraDistance") private var extraDistance = 0.20
    @AppStorage("minimumPayPerKM") private var minimumPayPerKM = 1.50
    @State private var estimatedTime = false
    @State private var screenshotDate: Date?
    @AppStorage("priorDeliveries") private var priorDeliveries = 0
    @State private var selection: PhotosPickerItem?
    @State private var pay = ""
    @State private var km = ""
    @State private var mins = ""
    @State private var busy = false
    @State private var notice = ""
    @State private var tab = 0
    @State private var speech = AVSpeechSynthesizer()
    @State private var confirmEnd = false
    private var rate: Double { vehicle == "Car" ? costCar : costBike }
    private var speed: Double { vehicle == "Car" ? carSpeed : bikeSpeed }
    private var todayOffers: [Offer] { store.offers.filter { Calendar.current.isDateInToday($0.date) && $0.completed } }
    private var todayTotal: Double { todayOffers.reduce(0) { $0 + $1.pay } }
    private var model: ProfitModel { ProfitModel(speed: speed, wait: pickupWait, extraDistance: extraDistance, costPerKM: rate, target: target, minPayPerKM: minimumPayPerKM) }
    private func netPay(_ offer: Offer) -> Double { model.netPay(offer) }
    private func netHourly(_ offer: Offer) -> Double { model.netHourly(offer) }
    private func verdict(_ offer: Offer) -> String { model.verdict(offer) }
    private func verdictColor(_ offer: Offer) -> Color { verdict(offer) == "STRONG OFFER" ? lime : verdict(offer) == "BORDERLINE" ? .yellow : .orange }
    private func estimateTime() {
        guard let distance = Double(km), distance.isFinite, distance > 0, distance <= 1000 else { return }
        mins = String(Int(model.minutes(for: distance)))
        estimatedTime = true
    }
    private var current: Offer? {
        guard let p = Double(pay), let k = Double(km), let m = Double(mins), p.isFinite, k.isFinite, m.isFinite, p > 0, k > 0, m > 0, p <= 10000, k <= 1000, m >= 0.1, m <= 1440 else { return nil }
        return Offer(pay: p, km: k, minutes: m)
    }
    private var shiftOffers: [Offer] { guard let start = store.shiftStart else { return [] }; return store.offers.filter { $0.date >= start && $0.completed } }
    private var total: Double { shiftOffers.reduce(0) { $0 + $1.pay } }
    private var shiftCost: Double { shiftOffers.reduce(0) { $0 + $1.km * (1 + extraDistance) * rate } + (vehicle == "E-bike" ? passCost : 0) }
    var body: some View {
        TabView(selection: $tab) {
            page("Overview", subtitle: "YOUR DELIVERY INTELLIGENCE") { home }.tabItem { Label("Home", systemImage: "house") }.tag(0)
            page("Offer scanner", subtitle: "ON-DEVICE • PRIVATE") { scanner }.tabItem { Label("Analyse", systemImage: "viewfinder") }.tag(1)
            page("Activity", subtitle: "YOUR DELIVERY LOG") { history }.tabItem { Label("Activity", systemImage: "chart.bar.xaxis") }.tag(2)
            page("Preferences", subtitle: "MAKE EVERY KILOMETRE COUNT") { settings }.tabItem { Label("Settings", systemImage: "gearshape") }.tag(3)
        }.tint(lime)
        .onChange(of: selection) { _, item in
            guard let item else { return }
            Task { busy = true; screenshotDate = nil; defer { busy = false; selection = nil }; do { guard let data = try await item.loadTransferable(type: Data.self) else { notice = "Could not load image."; return }; await scan(data) } catch { notice = error.localizedDescription } }
        }
    }
    private func page<C: View>(_ title: String, subtitle: String, @ViewBuilder content: () -> C) -> some View {
        ScrollView { VStack(alignment: .leading, spacing: 18) {
            HStack { Image(systemName: "bolt.fill").foregroundStyle(lime); Text("dashiq.").font(.system(size: 30, weight: .heavy, design: .rounded)); Spacer(); Text("NATIVE / 03").font(.caption2.monospaced()).foregroundStyle(.secondary) }
            Text(subtitle).font(.caption2.weight(.semibold)).tracking(2).foregroundStyle(lime)
            Text(title).font(.largeTitle.bold())
            content()
        }.padding(20).padding(.bottom, 24) }.background {
            LinearGradient(colors: [Color(red: 0.07, green: 0.12, blue: 0.11), ink, ink], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
        }.scrollDismissesKeyboard(.interactively)
    }
    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content).padding(18).frame(maxWidth: .infinity, alignment: .leading).background(LinearGradient(colors: [panel, ink.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 24)).overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(.white.opacity(0.08)) }
    }
    private func metric(_ label: String, _ value: String) -> some View { VStack(alignment: .leading, spacing: 5) { Text(label).font(.caption).foregroundStyle(.secondary); Text(value).font(.title3.bold().monospacedDigit()).minimumScaleFactor(0.6).lineLimit(1) }.frame(maxWidth: .infinity, alignment: .leading) }
    private func action(_ title: String, icon: String, perform: @escaping () -> Void) -> some View { Button(action: perform) { Label(title, systemImage: icon).font(.headline).frame(maxWidth: .infinity).padding(15).background(lime, in: RoundedRectangle(cornerRadius: 14)).foregroundStyle(ink) }.buttonStyle(.plain) }
    private var home: some View {
        VStack(spacing: 14) {
            card {
                HStack { Text("SHIFT EARNINGS").font(.caption.weight(.semibold)).foregroundStyle(.secondary); Spacer(); Text(store.shiftStart == nil ? "OFF SHIFT" : "● ON SHIFT").font(.caption.bold()).foregroundStyle(lime) }
                Text(money(total)).font(.system(size: 48, weight: .bold, design: .rounded)).monospacedDigit()
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    let hours = store.shiftStart.map { max(0, context.date.timeIntervalSince($0) / 3600) } ?? 0
                    HStack { metric("Gross / online hr", hours > 0 ? money(total / hours) : "—"); metric("Completed", "\(shiftOffers.count)"); metric("Est. net", money(total - (store.shiftStart == nil ? 0 : shiftCost))) }
                }
                if store.shiftStart == nil { action("Start shift", icon: "play.fill") { store.shiftStart = Date() } } else { Button("End shift") { confirmEnd = true }.foregroundStyle(.secondary).confirmationDialog("End this shift? Your completed deliveries stay in Activity.", isPresented: $confirmEnd) { Button("End shift", role: .destructive) { store.shiftStart = nil } } }
            }
            action("Scan latest screenshot", icon: "viewfinder") { tab = 1; Task { await latestScreenshot() } }.disabled(busy)
            card {
                HStack { Text("DAILY TARGET").font(.caption.bold()).foregroundStyle(.secondary); Spacer(); Text("\(Int(min(100, todayTotal / dailyGoal * 100)))%").font(.caption.bold()).foregroundStyle(lime) }
                Text(money(todayTotal)).font(.title.bold().monospacedDigit())
                ProgressView(value: min(todayTotal, dailyGoal), total: dailyGoal).tint(lime)
                Text("\(money(max(0, dailyGoal - todayTotal))) remaining of \(money(dailyGoal))").font(.caption).foregroundStyle(.secondary)
                if !todayOffers.isEmpty {
                    Chart(todayOffers) { offer in
                        BarMark(x: .value("Time", offer.date, unit: .hour), y: .value("Payout", offer.pay)).foregroundStyle(lime.gradient).cornerRadius(4)
                    }.chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) }.frame(height: 105)
                }
            }
            card {
                Text("TODAY'S PERFORMANCE").font(.caption.bold()).foregroundStyle(.secondary)
                HStack { metric("Deliveries", "\(todayOffers.count)"); metric("Avg. payout", money(todayOffers.isEmpty ? 0 : todayTotal / Double(todayOffers.count))); metric("Offer km", todayOffers.reduce(0) { $0 + $1.km }.formatted(.number.precision(.fractionLength(1)))) }
            }
            card { HStack { Image(systemName: vehicle == "Car" ? "car.fill" : "bicycle").foregroundStyle(lime); Text(vehicle + " mode").font(.headline); Spacer(); Button("Change") { tab = 3 } }; Text("Net hourly target: \(money(target))").foregroundStyle(.secondary).font(.subheadline) }
            card { let done = max(0, priorDeliveries + store.offers.filter(\.completed).count); Text("FAST PAY TRACKER").font(.caption.bold()).foregroundStyle(.secondary); Text("\(done) / 25 deliveries").font(.title2.bold()); ProgressView(value: Double(min(done,25)), total: 25).tint(lime); Text("Delivery-count tracker only. Other eligibility conditions may apply.").font(.caption).foregroundStyle(.secondary) }
        }
    }
    private var scanner: some View {
        VStack(spacing: 14) {
            action("Latest screenshot", icon: "photo.on.rectangle") { Task { await latestScreenshot() } }.disabled(busy)
            PhotosPicker(selection: $selection, matching: .images) { Label("Choose screenshot", systemImage: "photo").font(.headline).frame(maxWidth: .infinity).padding(12) }.disabled(busy)
            if busy { ProgressView("Reading screenshot…") }
            if let date = screenshotDate { Text("Screenshot · " + date.formatted(date: .omitted, time: .shortened)).font(.caption.monospaced()).foregroundStyle(.secondary) }
            if !notice.isEmpty { Text(notice).font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
            card { Text("VERIFY OFFER").font(.caption.bold()).foregroundStyle(.secondary); field("Payout (AUD)", $pay); field("Distance (km)", $km); field("Estimated total minutes", $mins); Button("Estimate time from distance") { estimateTime() }.font(.subheadline.bold()).foregroundStyle(lime); if estimatedTime { Text("Modelled time — check restaurant wait and route.").font(.caption).foregroundStyle(.yellow) }; Text("Confirm the OCR values and time estimate before logging.").font(.caption).foregroundStyle(.secondary) }
            if let offer = current {
                let net = netHourly(offer)
                card {
                    HStack { Image(systemName: "bolt.circle.fill"); Text(verdict(offer)).font(.headline.bold()); Spacer(); Text("ESTIMATE").font(.caption2.monospaced()) }.foregroundStyle(verdictColor(offer))
                    Text(money(offer.pay)).font(.system(size: 50, weight: .heavy, design: .rounded)).monospacedDigit()
                    HStack { metric("Gross / hr", money(offer.hourly)); metric("Est. net / hr", money(net)); metric("Pay / km", money(offer.perKM)) }
                    ProgressView(value: min(1, max(0, net / target))).tint(verdictColor(offer))
                    HStack { metric("Max time at target", "\(Int(max(0, netPay(offer) * 60 / target))) min"); metric("Est. travel", (offer.km * (1 + extraDistance)).formatted(.number.precision(.fractionLength(1))) + " km") }
                    Text("Estimate excludes fixed pass costs and tax. Time and extra travel are assumptions, not a DoorDash guarantee.").font(.caption).foregroundStyle(.secondary)
                    Button("Hear recommendation") { speak(verdict(offer), net: net) }.foregroundStyle(lime)
                }
                action("Log accepted", icon: "checkmark") { save(offer, accepted: true) }
                Button("Log declined") { save(offer, accepted: false) }.foregroundStyle(.secondary)
            }
        }
    }
    private func field(_ name: String, _ binding: Binding<String>) -> some View { HStack { Text(name).font(.subheadline); Spacer(); TextField("—", text: binding).keyboardType(.decimalPad).multilineTextAlignment(.trailing).font(.title3.monospacedDigit()).frame(width: 100).padding(8).background(ink, in: RoundedRectangle(cornerRadius: 8)) } }
    private var history: some View {
        VStack(spacing: 12) {
            if store.offers.isEmpty { card { Text("No offers logged yet.").foregroundStyle(.secondary) } }
            ForEach(store.offers.reversed()) { offer in
                card { HStack { Text(money(offer.pay)).font(.title2.bold()); Spacer(); Text(offer.completed ? "COMPLETED" : offer.accepted ? "ACCEPTED" : "DECLINED").font(.caption.bold()).foregroundStyle(offer.accepted ? lime : Color.gray) }; Text("\(offer.km.formatted()) km • \(offer.minutes.formatted()) min • \(money(offer.hourly))/hr estimated").font(.subheadline).foregroundStyle(.secondary); Text(offer.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary); if offer.accepted && !offer.completed { Button("Mark completed") { if let index = store.offers.firstIndex(where: { $0.id == offer.id }) { store.offers[index].completed = true } }.foregroundStyle(lime) }; Button("Remove", role: .destructive) { store.offers.removeAll { $0.id == offer.id } }.font(.caption) }
            }
        }
    }
    private var settings: some View {
        VStack(spacing: 14) {
            card { Text("VEHICLE").font(.caption.bold()).foregroundStyle(.secondary); Picker("Vehicle", selection: $vehicle) { Text("E-bike").tag("E-bike"); Text("Car").tag("Car") }.pickerStyle(.segmented); Text("Target net hourly rate: \(money(target))"); Slider(value: $target, in: 15...100, step: 1); Text("Bike variable cost / km: \(money(costBike))"); Slider(value: $costBike, in: 0...2, step: 0.05); Text("Car variable cost / km: \(money(costCar))"); Slider(value: $costCar, in: 0...2, step: 0.05); Text("Bike pass cost allocated to this shift: \(money(passCost))"); Slider(value: $passCost, in: 0...50, step: 1) }
            card {
                Text("INTELLIGENCE MODEL").font(.caption.bold()).foregroundStyle(.secondary)
                Text("Daily gross target: \(money(dailyGoal))"); Slider(value: $dailyGoal, in: 25...1000, step: 25)
                Text("Minimum payout / km: \(money(minimumPayPerKM))"); Slider(value: $minimumPayPerKM, in: 0.5...5, step: 0.25)
                Text("Bike moving speed: \(Int(bikeSpeed)) km/h"); Slider(value: $bikeSpeed, in: 8...30, step: 1)
                Text("Car moving speed: \(Int(carSpeed)) km/h"); Slider(value: $carSpeed, in: 10...60, step: 1)
                Text("Pickup / handoff buffer: \(Int(pickupWait)) min"); Slider(value: $pickupWait, in: 1...20, step: 1)
                Text("Extra travel allowance: \(Int(extraDistance * 100))%"); Slider(value: $extraDistance, in: 0...1, step: 0.05)
            }
            card {
                Text("QUICK SCAN SHORTCUT").font(.caption.bold()).foregroundStyle(lime)
                Text("In Shortcuts, combine Take Screenshot → Analyse DashIQ Offer → Speak Text. Assign the shortcut to AssistiveTouch if available.").font(.subheadline)
                Text("Use while stopped. The shortcut analyses only the image you explicitly supply; it never accepts or declines offers.").font(.caption).foregroundStyle(.secondary)
                Link("Open Shortcuts", destination: URL(string: "shortcuts://")!).foregroundStyle(lime)
            }
            card { Toggle("Voice feedback when logging", isOn: $voice); Stepper("Prior completed deliveries: \(priorDeliveries)", value: $priorDeliveries, in: 0...100000); Text("All records stay on this device. Estimates are not guaranteed DoorDash payouts. Operate only when safely stopped.").font(.caption).foregroundStyle(.secondary) }
        }
    }
    private func save(_ offer: Offer, accepted: Bool) { var copy = offer; copy.accepted = accepted; store.offers.append(copy); let net = netHourly(offer); UINotificationFeedbackGenerator().notificationOccurred(verdict(offer) == "STRONG OFFER" ? .success : .warning); if voice { speak(verdict(offer), net: net) }; notice = "Offer logged."; pay = ""; km = ""; mins = ""; estimatedTime = false; screenshotDate = nil }
    private func speak(_ verdict: String, net: Double) { let utterance = AVSpeechUtterance(string: "\(verdict). Estimated net \(Int(net)) dollars per hour."); utterance.voice = AVSpeechSynthesisVoice(language: "en-AU"); speech.stopSpeaking(at: .immediate); speech.speak(utterance) }
    private func latestScreenshot() async {
        guard !busy else { return }; busy = true; screenshotDate = nil; defer { busy = false }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { notice = "Photo access is unavailable. Use Choose screenshot instead."; return }
        let options = PHFetchOptions(); options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]; options.fetchLimit = 100
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        var found: PHAsset?
        for index in 0..<assets.count { let asset = assets.object(at: index); if asset.mediaSubtypes.contains(.photoScreenshot) { found = asset; break } }
        guard let asset = found else { notice = "No screenshot found in the 100 most recent accessible images. Choose one manually."; return }
        screenshotDate = asset.creationDate
        let requestOptions = PHImageRequestOptions(); requestOptions.deliveryMode = .highQualityFormat; requestOptions.isNetworkAccessAllowed = false
        let data: Data? = await withCheckedContinuation { continuation in PHImageManager.default().requestImageDataAndOrientation(for: asset, options: requestOptions) { data, _, _, info in
            if (info?[PHImageResultIsDegradedKey] as? Bool) == true { return }
            continuation.resume(returning: data)
        } }
        guard let data else { notice = "Screenshot unavailable offline. Choose one manually."; return }; await scan(data)
    }
    private func scan(_ data: Data) async {
        pay = ""; km = ""; mins = ""; notice = ""; estimatedTime = false
        do {
            let raw = try await Task.detached(priority: .userInitiated) { () -> String in
                let request = VNRecognizeTextRequest(); request.recognitionLevel = .accurate; request.recognitionLanguages = ["en-US"]; request.usesLanguageCorrection = false
                try VNImageRequestHandler(data: data, options: [:]).perform([request]); return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            }.value
            let parsed = OfferFields.parse(raw); pay = parsed.pay.map { String($0) } ?? ""; km = parsed.km.map { String($0) } ?? ""; mins = parsed.minutes.map { String($0) } ?? ""; if parsed.minutes == nil && parsed.km != nil { estimateTime() }; notice = "Screenshot read. Verify payout, distance and time before logging."
        } catch { notice = "Unable to read screenshot. Enter offer manually." }
    }
}
