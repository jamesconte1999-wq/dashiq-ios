import SwiftUI

extension Dashboard {
    func liveQuote(_ reading: DisplayCapture.Reading) -> Quote {
        let value = reading.offer
        let distance = value.km * (1 + extraDistance)
        let speed = max(1, bike ? bikeSpeed : carSpeed)
        let estimate = ceil(distance * 60 / speed + pickupWait + Double(value.drops - 1) * 4)
        let offer = Offer(pay:value.pay, km:value.km, minutes:value.minutes ?? max(1,estimate),
                          area:area, vehicle:vehicle, cost:distance * (bike ? costBike : costCar),
                          count:value.drops, source:reading.id.uuidString, platform:value.platform)
        return Quote(offer:offer, target:target, floorKM:minimumPayPerKM)
    }

    var liveDashboard: some View {
        Tile {
            HStack {
                Label("Live offers",systemImage:"viewfinder").font(.headline)
                Spacer()
                eyebrow(capture.active ? "\(capture.frames) frames" : "Beta")
            }
            Text(capture.status).font(.subheadline.bold()).foregroundStyle(capture.active ? lime : sky)
            if capture.active {
                TimelineView(.periodic(from:.now, by:1)) { context in
                    let recent = capture.readings.filter { context.date.timeIntervalSince($0.time) < 60 }
                    VStack(alignment:.leading,spacing:10) {
                        ForEach(recent) { reading in
                            liveRow(reading, now:context.date)
                        }
                        if recent.isEmpty {
                            Text("Waiting for a visible offer with a price, distance and Accept or Match button.").font(.footnote)
                        } else {
                            Text("Recent scans only. Check availability in the driver app.").font(.caption)
                        }
                    }
                }
                Action("Stop capture","stop.circle.fill",primary:false) { capture.stop() }
            } else {
                Text("iOS shares everything visible, including notifications. DashIQ reads frames on device without saving video or audio. Stop before opening private apps.").font(.footnote).foregroundStyle(.secondary)
                Action("Start display capture","record.circle") { capture.start() }
            }
            Toggle("Speak verdicts",isOn:$voice).font(.subheadline)
        }
    }

    func liveRow(_ reading: DisplayCapture.Reading, now: Date) -> some View {
        let q = liveQuote(reading)
        let service = reading.offer.platform
        let logged = book.offers.contains { $0.source == reading.id.uuidString }
        let age = max(0,Int(now.timeIntervalSince(reading.time)))
        return VStack(alignment:.leading,spacing:7) {
            Divider()
            HStack {
                eyebrow(service == .unknown ? "Check platform" : service.rawValue)
                Spacer()
                Text("\(age)s ago").font(.caption.monospacedDigit())
            }
            HStack {
                Text(q.verdict).foregroundStyle([Color.orange,Color.yellow,lime][q.grade])
                Spacer()
                Text("\(money(q.hourly))/h").monospacedDigit()
            }.font(.headline)
            Text("\(money(q.offer.pay)) · \(fmt(q.offer.km)) km · \(reading.offer.minutes == nil ? "~" : "")\(fmt(q.offer.minutes)) min").font(.subheadline)
            Button(logged ? "Logged" : "Review offer") {
                reset()
                platform = service
                source = reading.id.uuidString
                pay = String(q.offer.pay)
                km = String(q.offer.km)
                mins = reading.offer.minutes.map { String($0) } ?? ""
                drops = q.offer.drops
                review = true
                notice = "Live scan · verify platform and figures."
                tab = 1
            }.disabled(logged || busy).frame(minHeight:40)
        }
    }
}
