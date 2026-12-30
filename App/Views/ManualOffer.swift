import DashCore
import DashVision
import Photos
import PhotosUI
import SwiftUI

/// The fallback when screen reading is off: a screenshot, or a few numbers. Same reader, same decision engine.
struct ManualOffer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var item: PhotosPickerItem?
    @State private var busy = false
    @State private var message = ""
    @State private var pay = ""
    @State private var km = ""
    @State private var minutes = ""
    @State private var restaurant = ""
    @State private var drops = 1
    @State private var platform = Platform.doorDash
    @State private var scanned: LiveOffer?
    @State private var picture: Analyst.Picture?
    var incoming: String?

    var body: some View {
        SheetScaffold(title: "Check an offer") {
            HStack(spacing: 10) {
                BigButton(busy ? "Reading" : "Latest screenshot", "viewfinder") { Task { await latest() } }
                PhotosPicker(selection: $item, matching: .images) { Image(systemName: "photo.on.rectangle").font(.title3).foregroundStyle(Ink.text).frame(width: 60, height: 56).background(Ink.raised, in: .rect(cornerRadius: 18)) }.accessibilityLabel("Choose a photo")
            }.disabled(busy)
            if !message.isEmpty { Label(message, systemImage: "info.circle.fill").font(.subheadline).foregroundStyle(Ink.sky) }
            if let a = picture?.assessment, let offer = live {
                Panel {
                    HStack {
                        Image(systemName: a.verdict.symbol).font(.title3.weight(.heavy)).foregroundStyle(Ink.base).frame(width: 42, height: 42).background(a.verdict.tint, in: .circle)
                        Text(a.verdict.title).font(.title2.bold()).foregroundStyle(a.verdict.tint)
                        Spacer()
                        Text("\(Format.dollars(a.hourly.mid))/h").font(.figure(32)).foregroundStyle(Ink.text)
                    }
                    ForEach(a.reasons.prefix(4)) { r in Label { Text(r.text).foregroundStyle(Ink.text) } icon: { Image(systemName: r.symbol).foregroundStyle(r.tone.tint).frame(width: 22) }.font(.subheadline) }
                    if !offer.doubts.isEmpty { Text("Check: \(offer.doubts.joined(separator: ", ")).").font(.subheadline.weight(.semibold)).foregroundStyle(Ink.amber) }
                    HStack(spacing: 10) {
                        BigButton("Log declined", "xmark", .quiet) { log(offer, false) }
                        BigButton("Log accepted", "checkmark") { log(offer, true) }.disabled(model.trip != nil)
                    }
                }
            }
            Panel("Details", "pencil") {
                Picker("App", selection: $platform) { ForEach(Platform.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                HStack(spacing: 10) { field("Pay $", $pay); field("km", $km); field("min", $minutes) }
                TextField("Restaurant", text: $restaurant).padding(12).background(Ink.raised, in: .rect(cornerRadius: 12))
                Stepper("Drops: \(drops)", value: $drops, in: 1...9)
            }
        }
        .onChange(of: item) { if let item { Task { busy = true; defer { busy = false; self.item = nil }; if let d = try? await item.loadTransferable(type: Data.self) { await read(d) } else { message = "That image could not be opened." } } } }
        .onChange(of: [pay, km, minutes, restaurant, "\(drops)", platform.rawValue]) { assess() }
        .onAppear { if let incoming { apply(text: incoming) } }
    }

    private func field(_ label: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(Ink.soft)
            TextField("0", text: value).keyboardType(.decimalPad).font(.figure(24, .bold)).padding(10).background(Ink.raised, in: .rect(cornerRadius: 12))
        }.accessibilityElement(children: .combine)
    }
    private func number(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")) }
    private var live: LiveOffer? {
        guard let p = number(pay), p > 0, let k = number(km), k > 0 else { return nil }
        var o = scanned ?? LiveOffer()
        o.pay = p; o.km = k; o.minutes = number(minutes); o.platform = platform
        if drops != o.drops { o.drops = drops; o.dropsCertain = true }
        if scanned == nil { o.dropsCertain = true }
        o.merchants = restaurant.components(separatedBy: " + ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return o
    }
    private func assess() {
        guard let live else { picture = nil; return }
        let c = model.context(), j = model.journal, a = model.analyst
        Task { let p = await Task.detached { a.picture(live, journal: j, context: c) }.value; if self.live?.pay == live.pay { picture = p } }
    }
    private func log(_ live: LiveOffer, _ accepted: Bool) {
        guard let picture else { return }
        var o = model.analyst.record(live, picture: picture, me: model.me, preferences: model.preferences)
        o.id = UUID(); o.date = Date(); o.trail = []
        model.add(o, accepted: accepted)
        dismiss()
    }

    private func latest() async {
        busy = true; defer { busy = false }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { message = "Allow photo access in Settings, or pick an image."; return }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(format: "(mediaSubtypes & %d) != 0", PHAssetMediaSubtype.photoScreenshot.rawValue)
        options.fetchLimit = 1
        guard let asset = PHAsset.fetchAssets(with: .image, options: options).firstObject else { message = "No screenshot found."; return }
        let request = PHImageRequestOptions()
        request.deliveryMode = .highQualityFormat; request.isNetworkAccessAllowed = false
        let data: Data? = await withCheckedContinuation { done in PHImageManager.default().requestImageDataAndOrientation(for: asset, options: request) { d, _, _, _ in done.resume(returning: d) } }
        guard let data else { message = "That screenshot could not be opened."; return }
        await read(data)
        if let taken = asset.creationDate, Date().timeIntervalSince(taken) > 120 { message = "This screenshot is \(Format.minutes(Date().timeIntervalSince(taken) / 60)) old." }
    }
    private func read(_ data: Data) async {
        guard let image = UIImage(data: data)?.cgImage else { message = "That image could not be opened."; return }
        let result = await Task.detached(priority: .userInitiated) { () -> LiveOffer? in
            guard let grid = PixelGrid(image) else { return nil }
            var tracker = OfferTracker()
            for careful in [false, true] {
                guard let boxes = try? ScreenText.read(image, careful: careful), let r = OfferReader.read(boxes, cue: SceneCue(grid)) else { continue }
                _ = tracker.ingest(r, at: Date())
                if tracker.live != nil { break }
            }
            return tracker.live
        }.value
        guard let result else { message = "No complete offer was found. Type the numbers instead."; return }
        fill(result); message = "Read from your screenshot."
    }
    /// Text handed over by the older "DashIQ Scan" shortcut. It has no positions, so each line becomes a row.
    private func apply(text: String) {
        let lines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let boxes = lines.enumerated().map { TextBox($1, box: Box(0.05, 0.05 + 0.9 * Double($0) / Double(max(1, lines.count)), 0.8, OfferReader.money($1) != nil ? 0.03 : 0.012)) }
        var tracker = OfferTracker()
        _ = tracker.ingest(OfferReader.read(boxes), at: Date())
        if let live = tracker.live { fill(live); message = "Read from your shortcut." } else { message = "The shortcut text did not contain a complete offer." }
    }
    private func fill(_ o: LiveOffer) {
        scanned = o
        pay = String(format: "%.2f", o.pay)
        km = String(format: "%g", o.km)
        minutes = o.minutes.map { String(format: "%g", $0) } ?? ""
        restaurant = o.merchants.joined(separator: " + ")
        drops = o.drops
        platform = o.platform
        assess()
    }
}
