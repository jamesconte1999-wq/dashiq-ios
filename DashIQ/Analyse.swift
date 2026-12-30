import SwiftUI
import PhotosUI
import Photos
import Vision
import AVFoundation

extension Dashboard {
    var dasherButton: some View {
        Button {
            guard let url = URL(string:"shortcuts://run-shortcut?name=Back%20to%20Dasher") else { return }
            openURL(url) { opened in
                if opened {
                    replaceOnNextScan = source != nil && !review
                } else {
                    shortcutHelp = true
                }
            }
        } label: {
            Label("Back to Dasher",systemImage:"arrow.uturn.backward.circle.fill")
                .font(.headline).foregroundStyle(.white).frame(maxWidth:.infinity,minHeight:48)
                .background(Color(red:0.74,green:0.10,blue:0.12),in:RoundedRectangle(cornerRadius:16))
        }.buttonStyle(.plain)
    }

    var learnedWait: Double {
        waitEstimate(venue,pickups:pickupStops > 0 ? pickupStops : venue.components(separatedBy:" · ").count)
    }
    var estimate: Double {
        ceil(number(km) * (1 + extraDistance) * 60 / max(1,bikeSpeed) + learnedWait + Double(drops-1)*4)
    }
    var quote: Quote? {
        let p = number(pay), k = number(km), m = mins.isEmpty ? estimate : number(mins)
        guard p > 0, p <= 10000, k > 0, k <= 1000, m >= 1, m <= 1440 else { return nil }
        let cost = k * (1 + extraDistance) * (costBike)
        let o = Offer(pay:p,km:k,minutes:m,venue:venue.trimmingCharacters(in:.whitespacesAndNewlines),area:area,
                      vehicle:vehicle,cost:cost,count:drops,source:source,platform:platform,
                      orderCount:orders > 0 ? orders : nil, pickupCount:pickupStops > 0 ? pickupStops : nil,
                      offeredPay:p, timeEstimated:mins.isEmpty)
        return Quote(offer:o,target:target,floorKM:minimumPayPerKM)
    }
    var analyse: some View {
        page("Analyse") {
            HStack {
                Action(busy ? "Reading…" : "Latest screenshot","viewfinder") { Task { await latest() } }
                PhotosPicker(selection:$selection,matching:.images) {
                    Image(systemName:"photo.on.rectangle").frame(width:54,height:53)
                        .background(panel,in:RoundedRectangle(cornerRadius:17))
                }.accessibilityLabel("Choose screenshot")
            }.disabled(busy)
            if !notice.isEmpty { Text(notice).font(.subheadline).foregroundStyle(review ? cautionTone : sky) }
            if review && !rawPreview.isEmpty {
                DisclosureGroup("Recognised text · troubleshooting") {
                    Text(rawPreview).font(.caption.monospaced()).textSelection(.enabled)
                    Text("Not saved. May contain private delivery details.").font(.caption2).foregroundStyle(.secondary)
                }.padding(12).background(panel,in:RoundedRectangle(cornerRadius:12))
            }
            if let q = quote, !review && !busy { result(q) }
            Tile {
                HStack { eyebrow(demo ? "Example · no logging" : "Offer details"); Spacer()
                    Button("Clear") { reset() }
                }
                Picker("Platform",selection:$platform) {
                    ForEach(Platform.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                HStack {
                    entry("Pay · $",$pay)
                    entry("Trip · km",$km)
                    entry("Time · min",$mins,number(km) > 0 ? fmt(estimate) : "Auto")
                }
                if mins.isEmpty {
                    Text("Auto time includes \(fmt(learnedWait)) min pickup, \(fmt(extraDistance*100))% extra travel and 4 min per extra drop.").font(.caption).foregroundStyle(.secondary)
                }
                destinationEditor
                if checkDrops { Text("Drop-offs weren’t clear. Confirm the suggested count.").font(.caption).foregroundStyle(cautionTone) }
                Stepper("Drop-offs · \(drops)",value:$drops,in:1...9)
                DisclosureGroup("Orders and pickups") {
                    Stepper("Orders · \(orders == 0 ? "Unknown" : String(orders))",value:$orders,in:0...9)
                    Stepper("Pickups · \(pickupStops == 0 ? "Unknown" : String(pickupStops))",value:$pickupStops,in:0...9)
                }
                TextField("Pickup names",text:$venue,axis:.vertical).textFieldStyle(.roundedBorder)
                if review {
                    Action("I've checked the details","checkmark.shield") {
                        review = false; notice = "Details confirmed."; announce()
                    }.disabled(quote == nil)
                }
            }.disabled(busy)
            if !busy && !review && (quote == nil || demo) {
                Action(demo ? "Exit example" : "Try an example","sparkles",primary:false) {
                    let show = !demo; reset()
                    if show { demo = true; pay = "14.50"; km = "2.4"; mins = "17"; notice = "Example only · nothing will be saved."; announce() }
                }
            }
            Text("Check every figure while stopped. Logging only updates DashIQ. Decide in the driver app.").font(.footnote).foregroundStyle(.secondary)
        }.safeAreaInset(edge:.bottom,spacing:0) {
            VStack(spacing:8) {
                if let q = quote, !review && !demo && !busy {
                    if !pending.isEmpty { Text("Finish your current trip on Home first.").font(.caption) }
                    HStack {
                        Action("Log decline","xmark",primary:false) { log(q.offer,false) }
                        Action("Log accept","checkmark") { log(q.offer,true) }.disabled(!pending.isEmpty)
                    }
                }
                if legacyReturn && platform == .doorDash { dasherButton }
            }.padding(.horizontal,17).padding(.vertical,9).background(.ultraThinMaterial)
        }
    }
    func entry(_ label:String,_ value:Binding<String>,_ hint:String = "0") -> some View {
        VStack(alignment:.leading) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(hint,text:value).keyboardType(.decimalPad).font(.title3.bold().monospacedDigit())
                .padding(10).background(ink,in:RoundedRectangle(cornerRadius:12)).accessibilityLabel(label)
        }
    }
    func result(_ q:Quote) -> some View {
        let color = [cautionTone,nearTone,lime][q.grade]
        return Tile(color:color.opacity(0.11)) {
            Label(q.verdict,systemImage:["arrow.down.right.circle.fill","minus.circle.fill","checkmark.circle.fill"][q.grade])
                .foregroundStyle(color).font(.title2.bold())
            HStack(alignment:.firstTextBaseline) {
                Text(money(q.hourly)).font(.system(size:46,weight:.bold,design:.rounded)).tracking(-1.4).minimumScaleFactor(0.6).lineLimit(1)
                Text("/ hr").foregroundStyle(.secondary)
            }
            Text("\(money(q.offer.pay))  ·  \(fmt(q.offer.km)) km  ·  \(fmt(q.offer.minutes)) min  ·  \(q.offer.drops) \(q.offer.drops == 1 ? "drop" : "drops")").font(.subheadline.bold()).foregroundStyle(color)
            HStack { stat("Trip net",money(q.offer.net)); stat("Gross / km",money(q.offer.perKM)); stat("Time limit","\(q.limit) min") }
            Divider()
            Text(q.offer.perKM < minimumPayPerKM ? "Below your \(money(minimumPayPerKM))/km minimum." :
                    q.margin >= 0 ? "\(q.margin) min to spare at \(money(target))/hr." : "Needs to be \(-q.margin) min faster to hit your target.")
                .font(.subheadline.bold())
            Text("Estimated after travel costs, before pass and tax.").font(.caption).foregroundStyle(.secondary)
        }
    }
    func reset() {
        chosenDrop = nil; dropName = ""
        orders = 0; pickupStops = 0; checkDrops = false
        replaceOnNextScan = false
        pay = ""; km = ""; mins = ""; venue = ""; source = nil; drops = 1
        notice = ""; review = false; demo = false; rawPreview = ""; speech.stopSpeaking(at:.immediate)
    }
    func log(_ input:Offer,_ accepted:Bool) {
        if let id = input.source, book.offers.contains(where:{ $0.source == id }) {
            notice = "Already logged. Check Insights → History."; return
        }
        guard !accepted || pending.isEmpty else { return }
        var o = input
        if accepted && book.start == nil { begin() }
        if let id = o.source, let event = book.scans?.last(where:{ $0.source == id }) {
            o.area = event.area; o.seenAt = event.time
            book.scans?.removeAll { $0.source == id }
        }
        o.date = Date(); o.accepted = accepted
        book.offers.append(o); book.syncIdle(o.date,area:area); book.save(); reset()
        if accepted {
            tab = 0
            locator.configure(trackingShift)
            locator.stamp(.accept(o.id))
        } else { notice = "Decline logged." }
    }
    func announce() {
        guard let q = quote, !review else { return }
        let feedback: [UINotificationFeedbackGenerator.FeedbackType] = [.error,.warning,.success]
        UINotificationFeedbackGenerator().notificationOccurred(feedback[q.grade])
        guard voice else { return }
        let phrase = AVSpeechUtterance(string:"\(demo ? "Example. " : "")\(q.verdict). Estimated \(Int(q.hourly)) dollars per hour.")
        phrase.voice = AVSpeechSynthesisVoice(language:"en-AU")
        speech.stopSpeaking(at:.immediate); speech.speak(phrase)
    }
    func choose(_ item:PhotosPickerItem) async {
        guard !busy else { return }
        busy = true; reset(); defer { busy = false; selection = nil }
        guard let data = try? await item.loadTransferable(type:Data.self) else { notice = "Image unavailable. Try another or type the details."; return }
        await scan(data, id:item.itemIdentifier, caution:"Chosen image · verify its age and details.")
    }
    @discardableResult
    func latest(since:Date? = nil) async -> Bool {
        guard !busy else { return false }
        let auto = since != nil
        if auto && (!autoRead || book.start == nil || phase != .active || (!replaceOnNextScan && (!pay.isEmpty || !km.isEmpty || !mins.isEmpty || !venue.isEmpty))) { return true }
        busy = true; defer { busy = false }
        if !auto { tab = 1; reset() }
        let status = await PHPhotoLibrary.requestAuthorization(for:.readWrite)
        guard status == .authorized || status == .limited else {
            autoRead = false; tab = 1; notice = "Photo access unavailable. Use the photo button to choose an image."; return true
        }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key:"creationDate",ascending:false)]
        options.fetchLimit = 100
        let assets = PHAsset.fetchAssets(with:.image,options:options)
        var found: PHAsset?
        for index in 0..<assets.count {
            let asset = assets.object(at:index)
            if asset.mediaSubtypes.contains(.photoScreenshot) { found = asset; break }
        }
        guard let asset = found else { if !auto { notice = "No accessible screenshot. Tap the photo button to choose one." }; return !auto }
        let age = -(asset.creationDate?.timeIntervalSinceNow ?? -999)
        let id = asset.localIdentifier
        if let since {
            guard let date = asset.creationDate, date >= since.addingTimeInterval(-1), age <= 90, id != seenAsset else { return false }
        }
        if auto && ((lastExplicitScan.map { $0 >= (since ?? .distantPast) } ?? false) || (!replaceOnNextScan && (!pay.isEmpty || !km.isEmpty || !mins.isEmpty || !venue.isEmpty)) || phase != .active) { return true }
        tab = 1
        if book.offers.contains(where:{ $0.source == id }) { notice = "Already logged. Check Insights → History."; return true }
        let optionsImage = PHImageRequestOptions()
        optionsImage.deliveryMode = .highQualityFormat; optionsImage.isNetworkAccessAllowed = false
        let data: Data? = await withCheckedContinuation { continuation in
            PHImageManager.default().requestImageDataAndOrientation(for:asset, options:optionsImage) { data,_,_,info in
                if (info?[PHImageResultIsDegradedKey] as? Bool) == true { return }
                continuation.resume(returning:data)
            }
        }
        guard let data else { notice = "Screenshot unavailable offline. Choose an image manually."; return true }
        let caution = age > 90 || age < -2 ? "Older or undated screenshot." : (id == seenAsset ? "Previously scanned screenshot." : "")
        seenAsset = id
        await scan(data,id:id,caution:caution)
        return true
    }
    func importShortcut(_ raw: String) {
        tab = 1
        applyRecognisedText(raw, id:nil, caution:"", weak:false)
    }
    func applyRecognisedText(_ raw: String, id: String?, caution: String, weak: Bool) {
        reset(); source = id; platform = Platform.detect(raw)
        rawPreview = raw
        let fields = OfferFields.parse(raw)
        pay = fields.pay.map { String($0) } ?? ""; km = fields.km.map { String($0) } ?? ""
        mins = fields.minutes.map { String($0) } ?? ""
        applyRoute(fields.route)
        if let name = DropArea.match(raw,names:savedAreas.map(\.area),route:fields.route) {
            chosenDrop = savedAreas.first { $0.area == name }?.location
            dropName = name+" · check"
        }
        review = fields.uncertain || checkDrops || weak || !caution.isEmpty || quote == nil
        if raw.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            notice = "No text detected. Try again with the offer fully visible."
        } else {
            notice = review ? "\(caution) Check the figures before rating this offer." : (mins.isEmpty ? "Offer read · travel time estimated." : "Offer read · check the figures.")
        }
        if phase == .active { announce() }
    }
    func scan(_ data:Data,id:String?,caution:String) async {
        do {
            let (raw,weak) = try await Task.detached(priority:.userInitiated) { () -> (String,Bool) in
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate; request.recognitionLanguages = ["en-US"]
                request.usesLanguageCorrection = false
                try VNImageRequestHandler(data:data,options:[:]).perform([request])
                let rows = (request.results ?? []).compactMap { $0.topCandidates(1).first }
                let raw = rows.map(\.string).joined(separator:"\n")
                let weak = rows.contains { $0.confidence < 0.65 && $0.string.contains(where:{ $0.isNumber }) }
                return (raw,weak)
            }.value
            applyRecognisedText(raw, id:id, caution:caution, weak:weak)
        } catch { notice = "Couldn’t read the screenshot. Type the details below." }
    }
}
