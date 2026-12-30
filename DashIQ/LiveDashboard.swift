import SwiftUI

enum HomeLayout: String, CaseIterable {
    case focus = "Focus", compare = "Compare", shift = "Shift"
}

extension Dashboard {
    var layoutPicker: some View {
        Picker("Dashboard layout",selection:$layout) {
            ForEach(HomeLayout.allCases,id:\.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented)
    }

    func waitEstimate(_ names:String, pickups:Int) -> Double {
        let key = names.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        if !key.isEmpty {
            let waits = done.filter { $0.venue?.lowercased() == key && $0.area == area && ($0.pickupCount ?? 1) == max(1,pickups) }.compactMap(\.wait).suffix(10)
            if waits.count >= 3 { return waits.reduce(0,+) / Double(waits.count) }
        }
        return pickupWait * Double(max(1,pickups))
    }

    func liveQuote(_ reading: DisplayCapture.Reading) -> Quote {
        let value = reading.offer
        let distance = value.km * (1 + extraDistance)
        let speed = max(1, bike ? bikeSpeed : carSpeed)
        let names = value.route.names.joined(separator:" · ")
        let wait = waitEstimate(names, pickups:value.route.pickups ?? value.route.names.count)
        let estimate = ceil(distance * 60 / speed + wait + Double(value.drops - 1) * 4)
        let offer = Offer(pay:value.pay, km:value.km, minutes:value.minutes ?? max(1,estimate),
                          venue:names, area:area, vehicle:vehicle, cost:distance * (bike ? costBike : costCar),
                          count:value.drops, source:reading.id.uuidString, platform:value.platform,
                          orderCount:value.route.orders, pickupCount:value.route.pickups, offeredPay:value.pay, timeEstimated:value.minutes == nil)
        return Quote(offer:offer, target:target, floorKM:minimumPayPerKM)
    }

    func speakLive(_ reading:DisplayCapture.Reading) {
        guard voice, reading.time.timeIntervalSinceNow > -8 else { return }
        let value = reading.offer
        let q = liveQuote(reading)
        if !pending.isEmpty { capture.say("Trip in progress. Check for an add-on."); return }
        let count = value.route.dropLabel
        let phrase = value.needsCheck ? "Check details. \(count)." :
            "\(q.verdict). \(Int(q.hourly)) dollars per hour estimated. \(count)."
        capture.say(phrase)
    }

    var liveDashboard: some View {
        VStack(spacing:12) {
            if !samples.isEmpty {
                HStack {
                    eyebrow("Sample offers · no logging")
                    Spacer()
                    Button("Exit preview") { samples = [] }.frame(minHeight:44)
                }
                ForEach(Array(samples.prefix(layout == .compare ? 2 : 1))) { item in
                    liveRow(item,now:item.time,sample:true)
                }
            } else if capture.active {
                HStack {
                    Circle().fill(capture.frames > 0 ? lime : cautionTone).frame(width:8,height:8)
                    Text(capture.status).font(.footnote.bold())
                    Spacer()
                    Button { voice.toggle() } label: {
                        Image(systemName:voice ? "speaker.wave.2.fill" : "speaker.slash.fill").frame(width:42,height:44)
                    }.accessibilityLabel(voice ? "Mute verdicts" : "Speak verdicts")
                    Button("Stop") { capture.stop() }.foregroundStyle(cautionTone).frame(minHeight:44)
                }
                TimelineView(.periodic(from:.now,by:1)) { context in
                    let recent = capture.readings.filter { context.date.timeIntervalSince($0.time) < 60 }
                    VStack(spacing:10) {
                        ForEach(Array(recent.prefix(layout == .compare ? 2 : 1))) { reading in
                            liveRow(reading,now:context.date)
                        }
                        if recent.isEmpty {
                            Tile {
                                Label("Waiting for an offer",systemImage:"viewfinder").font(.headline)
                                Text("Open the offer in Dasher or Uber Driver. Only the visible screen can be read.").font(.subheadline)
                                Text(capture.hint).font(.footnote).foregroundStyle(sky)
                            }
                        } else if recent.count > 1 && layout != .compare {
                            Button("Compare with previous offer") { layout = .compare }.frame(minHeight:44)
                        }
                    }
                }
                DisclosureGroup("Capture details") {
                    HStack { stat("Frames read","\(capture.frames)"); stat("Offers","\(capture.matches)"); stat("Last OCR","\(capture.latency) ms") }
                    Text("On-device recognition. Availability and final pay can change. Check the driver app.").font(.caption)
                }.font(.footnote).padding(.horizontal,6)
            } else {
                Tile {
                    HStack {
                        Label("Live offers",systemImage:"viewfinder").font(.headline)
                        Spacer()
                        eyebrow("iOS 27")
                    }
                    if capture.status != "Ready" { Text(capture.status).foregroundStyle(sky).font(.footnote) }
                    Text("Reads everything visible, including notifications. No video or audio is saved. Stop before opening private apps.").font(.footnote).foregroundStyle(.secondary)
                    Action("Start display capture","record.circle") { capture.start() }
                    Toggle("Speak verdicts",isOn:$voice).font(.subheadline)
                    Button("Preview sample offers") {
                        let examples = [
                            "DoorDash\n$18.40\n4.2 km\n24 min\n2 orders\n2 pickups\nPickup 1: Bento House\nPickup 2: Northside Tea\n2 drop-offs\nAccept 35",
                            "Uber Eats\nDelivery\n$11.70\n22 min (3.3 km) total\n1 drop\nPickup: Orchard Pizza\nMatch"
                        ]
                        samples = examples.compactMap { LiveOffer($0) }.map { DisplayCapture.Reading(offer:$0) }
                    }.font(.footnote.bold()).frame(maxWidth:.infinity,minHeight:44)
                }
            }
        }
    }

    func liveRow(_ reading: DisplayCapture.Reading, now: Date, sample:Bool = false) -> some View {
        let q = liveQuote(reading)
        let v = reading.offer
        let route = v.route
        let logged = book.offers.contains { $0.source == reading.id.uuidString }
        let age = max(0,Int(now.timeIntervalSince(reading.time)))
        let tone = v.needsCheck ? cautionTone : [cautionTone,nearTone,layout == .compare ? sky : lime][q.grade]
        return Tile(color:layout == .compare ? Color(red:0.08,green:0.14,blue:0.19) : palette(0x20352A,0xFFFFFF)) {
            HStack {
                eyebrow(v.platform == .unknown ? "Check platform" : v.platform.rawValue)
                Spacer()
                Text(sample ? "Example" : "Scanned \(age)s ago").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack {
                Text(money(v.pay)).font(.system(size:layout == .compare ? 31 : 44,weight:.bold,design:.rounded)).minimumScaleFactor(0.6).lineLimit(1)
                Spacer()
                VStack(alignment:.trailing) {
                    if !v.needsCheck { Text("\(money(q.hourly))/h").font(.title3.bold().monospacedDigit()) }
                    Text(v.needsCheck ? "Check details" : q.verdict).font(.subheadline.bold())
                }.foregroundStyle(tone)
            }
            HStack {
                stat("Distance","\(fmt(v.km)) km")
                stat(v.minutes == nil ? "Estimated" : "Shown","\(fmt(q.offer.minutes)) min")
                stat("Drop-offs",route.stops.map { String($0) } ?? "Check",route.stops == nil ? cautionTone : .primary)
            }
            if route.orders != nil || route.pickups != nil {
                HStack {
                    if let orders = route.orders { Text(orders == 1 ? "1 order" : "\(orders) orders") }
                    if let pickups = route.pickups { Text(pickups == 1 ? "1 pickup" : "\(pickups) pickups") }
                }.font(.caption.bold()).foregroundStyle(sky)
            }
            if route.stops == nil && route.visibleDropLabels > 0 {
                Text("Visible drop-off labels · \(route.visibleDropLabels). Confirm the total.").font(.caption)
            }
            if route.names.isEmpty {
                Label("Pickup name unclear",systemImage:"storefront").font(.footnote).foregroundStyle(.secondary)
            } else {
                ForEach(route.names,id:\.self) { name in
                    Label(name,systemImage:"storefront").font(.subheadline.bold())
                }
            }
            if route.addOn { Text("Possible add-on. Check the combined totals.").font(.caption).foregroundStyle(cautionTone) }
            if !sample && !logged && !busy && !route.addOn {
                HStack {
                    if !v.needsCheck && route.stops != nil && v.platform != .unknown && pending.isEmpty {
                        Action("Log accept","checkmark") { log(q.offer,true) }
                    }
                    Action("Review","square.and.pencil",primary:false) { reviewScan(reading) }
                }
            } else if logged { Label("Logged",systemImage:"checkmark.circle").foregroundStyle(lime) }
        }
    }

    func reviewScan(_ reading:DisplayCapture.Reading) {
        let value = reading.offer
        reset()
        platform = value.platform
        source = reading.id.uuidString
        pay = String(value.pay)
        km = String(value.km)
        mins = value.minutes.map { String($0) } ?? ""
        applyRoute(value.route)
        review = true
        notice = "Check the restaurant, drop-offs and totals before logging."
        tab = 1
    }

    func applyRoute(_ route:RouteDetails) {
        venue = route.names.joined(separator:" · ")
        drops = route.suggestedDrops
        orders = route.orders ?? 0
        pickupStops = route.pickups ?? 0
        checkDrops = route.stops == nil || route.conflict
    }
}
