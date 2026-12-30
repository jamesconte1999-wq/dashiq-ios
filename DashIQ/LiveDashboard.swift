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
        let speed = max(1, bikeSpeed)
        let names = value.route.names.joined(separator:" · ")
        let wait = waitEstimate(names, pickups:value.route.pickups ?? value.route.names.count)
        let estimate = ceil(distance * 60 / speed + wait + Double(value.drops - 1) * 4)
        let offer = Offer(pay:value.pay, km:value.km, minutes:value.minutes ?? max(1,estimate),
                          venue:names, area:area, vehicle:vehicle, cost:distance * (costBike),
                          count:value.drops, source:reading.id.uuidString, platform:value.platform,
                          orderCount:value.route.orders, pickupCount:value.route.pickups, offeredPay:value.pay, timeEstimated:value.minutes == nil)
        return Quote(offer:offer, target:target, floorKM:minimumPayPerKM)
    }

    func unlogged(_ now:Date) -> [LiveReading] {
        let keys = Set(capture.readings.map { $0.id.uuidString })
        let logged = Set(book.offers.compactMap(\.source).filter { keys.contains($0) })
        return LiveReading.visible(capture.readings,now:now,logged:logged)
    }

    func rateDifference(_ first:LiveReading,_ second:LiveReading) -> String {
        guard !first.offer.needsCheck, !second.offer.needsCheck else { return "Check missing trip details first" }
        let a = liveQuote(first), b = liveQuote(second)
        if planner.heading {
            func interval(_ quote:Quote,_ reading:LiveReading) -> ClosedRange<Double>? {
                if let exact = returnEstimate(quote,destination:autoDrop(reading)) { return exact.hourly...exact.hourly }
                if let range = returnRange(quote) { return range.lowHourly...range.highHourly }
                return nil
            }
            guard let x = interval(a,first),let y = interval(b,second) else {
                return "Return estimate unavailable"
            }
            if x.lowerBound > y.upperBound + 1 { return first.offer.platform.rawValue+" · stronger estimated return-inclusive rate" }
            if y.lowerBound > x.upperBound + 1 { return second.offer.platform.rawValue+" · stronger estimated return-inclusive rate" }
            return "Return estimates overlap · no clear winner"
        }
        let difference = abs(a.hourly - b.hourly)
        if difference < 1 { return "Similar estimated rates" }
        let higher = a.hourly > b.hourly ? first : second
        return "\(higher.offer.platform.rawValue) · +\(money(difference))/h estimated"
    }

    func comparison(_ pair:[LiveReading],now:Date,sample:Bool = false) -> some View {
        Tile(color:palette(0x14242F,0xFFFFFF)) {
            HStack {
                Label("Recent offers",systemImage:"square.stack.3d.up").font(.headline)
                Spacer()
                eyebrow("Focus")
            }
            ForEach(pair) { item in
                let v = item.offer
                let q = liveQuote(item)
                let age = max(0,Int(now.timeIntervalSince(item.time)))
                Divider()
                Button {
                    if !sample && !busy { reviewScan(item) }
                } label: {
                    VStack(alignment:.leading,spacing:7) {
                        HStack {
                            Text(v.platform.rawValue).font(.subheadline.bold()).foregroundStyle(v.platform == .doorDash ? lime : sky)
                            Spacer()
                            Text(sample ? "Example" : "\(age)s ago").font(.caption.monospacedDigit())
                            if !sample { Image(systemName:"chevron.right").font(.caption) }
                        }
                        HStack {
                            Text(money(v.pay)).font(.title.bold())
                            Spacer()
                            Text(v.needsCheck ? "Check details" : "\(money(q.hourly))/h").font(.title3.bold()).foregroundStyle(v.needsCheck ? cautionTone : Color.primary)
                        }.monospacedDigit()
                        Text("\(fmt(v.km)) km · \(v.minutes == nil ? "~" : "")\(fmt(q.offer.minutes)) min · \(v.route.dropLabel)").font(.subheadline)
                        if !sample { homeImpact(q,destination:autoDrop(item),compact:true) }
                        Text(v.route.names.isEmpty ? "Check pickup" : v.route.names.joined(separator:" · ")).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint(sample ? "Sample only" : "Review this offer")
            }
            if pair.count == 2 {
                Divider()
                Text(rateDifference(pair[0],pair[1])).font(.subheadline.bold()).foregroundStyle(sky)
            }
            Text("Check availability in each app. Tap a scan to review.").font(.caption).foregroundStyle(.secondary)
        }
    }

    func speakLive(_ reading:DisplayCapture.Reading) {
        guard voice, reading.time.timeIntervalSinceNow > -8 else { return }
        let value = reading.offer
        let q = liveQuote(reading)
        if !pending.isEmpty { capture.say("Trip in progress. Check for an add-on."); return }
        let now = Date()
        let pair = LiveReading.focus(unlogged(now),now:now,occupied:false)
        if pair.count == 2 && layout == .focus {
            let rates = pair.map { item -> String in
                let quote = liveQuote(item)
                let rate: String
                if item.offer.needsCheck { rate = "check details" }
                else if planner.heading, let estimate = returnEstimate(quote,destination:autoDrop(item)) {
                    rate = "estimated \(Int(estimate.hourly)) per hour including return"
                } else if planner.heading, let range = returnRange(quote) {
                    rate = "unknown destination, roughly \(Int(range.lowHourly)) to \(Int(range.highHourly)) per hour including return"
                } else if planner.heading { rate = "return estimate unavailable" }
                else { rate = "\(Int(quote.hourly)) per hour" }
                return "\(item.offer.platform.rawValue) \(rate)"
            }
            capture.say("Recent scans. " + rates.joined(separator:". "))
            return
        }
        if planner.heading && !value.needsCheck {
            if let impact = returnEstimate(q,destination:autoDrop(reading)) {
                capture.say("Estimated \(Int(impact.hourly)) per hour including the ride home. \(impact.minutes) minutes back.")
            } else if let range = returnRange(q) {
                capture.say("Destination unknown. Roughly \(range.lowMinutes) to \(range.highMinutes) minutes back. \(Int(range.lowHourly)) to \(Int(range.highHourly)) per hour including return.")
            } else { capture.say("\(q.verdict). Return estimate unavailable.") }
            return
        }
        let count = value.route.dropLabel
        let phrase = value.needsCheck ? "Check details. \(count)." :
            "\(q.verdict). \(Int(q.hourly)) dollars per hour estimated. \(count)."
        capture.say(value.platform == .unknown ? phrase : "\(value.platform.rawValue). \(phrase)")
    }

    var liveDashboard: some View {
        VStack(spacing:12) {
            if !samples.isEmpty {
                HStack {
                    eyebrow("Sample offers · no logging")
                    Spacer()
                    Button("Exit preview") { samples = [] }.frame(minHeight:44)
                }
                if layout == .focus && showPair && samples.count == 2 {
                    comparison(samples,now:Date(),sample:true)
                } else {
                    ForEach(Array(samples.prefix(layout == .compare ? 2 : 1))) { item in
                        liveRow(item,now:item.time,sample:true)
                    }
                }
                if layout == .focus {
                    Button(showPair ? "Show one sample" : "Simulate a second app offer") { showPair.toggle() }.frame(minHeight:44)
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
                    let recent = unlogged(context.date)
                    let focus = LiveReading.focus(recent,now:context.date,occupied:!pending.isEmpty)
                    let paired = layout == .focus && focus.count == 2
                    VStack(spacing:10) {
                        if paired {
                            comparison(focus,now:context.date)
                        } else {
                            ForEach(Array(recent.prefix(layout == .compare ? 4 : 1))) { reading in
                                liveRow(reading,now:context.date)
                            }
                        }
                        if recent.isEmpty {
                            Tile {
                                Label("Waiting for an offer",systemImage:"viewfinder").font(.headline)
                                Text("Open the offer in Dasher or Uber Driver. Only the visible screen can be read.").font(.subheadline)
                                Text(capture.hint).font(.footnote).foregroundStyle(sky)
                            }
                        } else if recent.count > (paired ? 2 : 1) && layout != .compare {
                            Button("See all \(recent.count) recent scans") { layout = .compare }.frame(minHeight:44)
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
                    Action("Start display capture","record.circle") { capture.start(areas:savedAreas.map(\.area)) }
                    Toggle("Speak verdicts",isOn:$voice).font(.subheadline)
                    Button("Preview sample offers") {
                        showPair = false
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
            if !sample && !route.addOn {
                if planner.heading,let name = v.destination { Text("Possible final drop · "+name).font(.caption) }
                homeImpact(q,destination:autoDrop(reading))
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
        chosenDrop = autoDrop(reading)
        dropName = value.destination.map { $0+" · check" } ?? ""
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
