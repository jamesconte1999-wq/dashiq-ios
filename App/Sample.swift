#if DEBUG || targetEnvironment(simulator)
import DashCore
import Foundation

/// Invented data for simulator screenshots. Compiled out of the installed app.
struct Sample {
    var journal = Journal()
    var preferences = Preferences()
    var lifecycle = Lifecycle()
    var home: Point?
    var me = Point(lat: -33.7969, lon: 151.1832)
    var sky: Sky?
    var live: [(LiveOffer, MapMarks?)] = []
    var question: Lifecycle.Question?

    static func named(_ name: String) -> Sample {
        var s = Sample()
        let now = Date(), cal = Demand.sydney
        var seed: UInt64 = 7
        func random() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) }
        let shops: [(String, Point, Double)] = [
            ("Guzman y Gomez", Point(lat: -33.79587, lon: 151.18411), 4), ("Lane Cove Chinese Kitchen", Point(lat: -33.8149, lon: 151.1690), 7),
            ("I Love Pizza", Point(lat: -33.8226, lon: 151.1968), 5), ("Seven Spices", Point(lat: -33.8142, lon: 151.1700), 12), ("Mamak", Point(lat: -33.7965, lon: 151.1826), 14),
        ]
        let areas = [Point(lat: -33.7969, lon: 151.1832), Point(lat: -33.8091, lon: 151.1846), Point(lat: -33.8148, lon: 151.1694), Point(lat: -33.8236, lon: 151.1950)]
        for day in 1...26 where day % 7 != 2 {
            let start = cal.date(bySettingHour: 17, minute: 10, second: 0, of: cal.date(byAdding: .day, value: -day, to: now)!)!
            var t = start
            var shift = Shift(start: start)
            for k in 0..<7 {
                let area = areas[(k + day) % 4], wait = 4 + random() * (area == areas[0] ? 9 : 17)
                s.journal.waits.append(Wait(point: Cell(area).centre, start: t, end: t.addingTimeInterval(wait * 60)))
                t = t.addingTimeInterval(wait * 60)
                let shop = shops[Int(random() * 4.99)]
                var o = Offer(offered: (8 + random() * 11).rounded() + 0.5, km: (18 + random() * 40).rounded() / 10, minutes: (13 + random() * 16).rounded())
                o.date = t; o.platform = random() > 0.25 ? .doorDash : .uber; o.merchants = [shop.0]; o.origin = Cell(area).centre; o.area = Gazetteer.bundled.suburb(at: area)?.name; o.pickup = shop.1
                if random() < 0.32 { o.status = .declined } else {
                    let actual = (o.minutes * (0.95 + random() * 0.35)).rounded()
                    o.status = .completed; o.milestones.accepted = t; o.actualMinutes = actual; o.waitMinutes = (shop.2 * (0.7 + random() * 0.6)).rounded(); t = t.addingTimeInterval(actual * 60); o.finished = t
                    o.log("Accepted. pickup screen shows \(shop.0)", at: o.date, automatic: true)
                }
                s.journal.offers.append(o)
            }
            shift.end = t
            s.journal.shifts.append(shift)
        }
        for shop in shops { s.journal.learn(shop.0, at: shop.1) }
        var pass = RidePass(start: now.addingTimeInterval(-20 * 3600), price: 36, allowance: 300, used: 124, hours: 72)
        pass.used = 124
        s.journal.passes = [pass]
        s.home = Point(lat: -33.8240, lon: 151.1720)
        s.sky = Sky(point: .chatswood, fetched: now, temperature: 24, feelsLike: 26, humidity: 68, wind: 17, gust: 34, windFrom: 140, rain: 0, code: 2, isDay: true,
                    hours: (0..<8).map { Sky.Hour(time: now.addingTimeInterval(Double($0) * 3600), temperature: 24 - Double($0) * 0.7, rain: $0 == 3 ? 0.8 : 0, rainChance: [5, 10, 35, 70, 55, 20, 10, 5][$0], wind: 17, gust: 34) },
                    sunset: now.addingTimeInterval(7200), uv: 4, source: .openMeteo)
        guard name != "ready" else { return s }

        s.journal.shifts.append(Shift(start: now.addingTimeInterval(-5040)))
        for (i, pay) in [13.5, 11.25, 16.8].enumerated() {
            var o = Offer(offered: pay, km: 3.1, minutes: 19)
            o.date = now.addingTimeInterval(-4700 + Double(i) * 1500); o.status = .completed; o.platform = .doorDash; o.merchants = [shops[i].0]; o.origin = Cell(areas[0]).centre; o.area = "Chatswood"
            o.milestones.accepted = o.date; o.actualMinutes = 18; o.finished = o.date.addingTimeInterval(1080)
            s.journal.offers.append(o)
        }
        s.journal.waits.append(Wait(point: Cell(areas[0]).centre, start: now.addingTimeInterval(-540), end: now))
        // Synthetic sample alerts for simulator screenshots. "Tap to view the details" was not collected from the phone.
        s.journal.alerts = (0..<3).map { DriverAlert(at: now.addingTimeInterval(Double($0) * -1500), platform: .doorDash, title: "New Order", body: "Tap to view the details") }

        var live = LiveOffer()
        live.platform = .doorDash; live.pay = 14.75; live.km = 4.4; live.minutes = 22; live.stops = 2; live.pickups = 1; live.drops = 1; live.dropsCertain = true
        live.merchants = ["Lane Cove Chinese Kitchen"]; live.firstSeen = now.addingTimeInterval(-9); live.lastSeen = now; live.expires = now.addingTimeInterval(32); live.frames = 3; live.confidence = 1
        let drop = Point(lat: -33.8213, lon: 151.1660)
        func marks(_ places: [Point]) -> MapMarks {
            let mid = Point(lat: -33.8090, lon: 151.1750)
            func m(_ p: Point) -> MapMarks.Mark { let o = mid.offset(to: p); return .init(x: 0.5 + o.east / 5200, y: 0.25 - o.north / 5200 / 2.17, kind: .place) }
            return MapMarks(you: m(s.me), pins: places.map(m))
        }
        switch name {
        case "offer":
            s.preferences.mode = .home
            s.live = [(live, marks([shops[1].1, drop]))]
        case "compare":
            var uber = live
            uber.id = UUID(); uber.platform = .uber; uber.pay = 8.2; uber.km = 5.1; uber.minutes = 27; uber.merchants = ["Mamak"]; uber.expires = now.addingTimeInterval(20); uber.firstSeen = now.addingTimeInterval(-20)
            s.live = [(uber, nil), (live, marks([shops[1].1, drop]))]
        case "trip":
            var o = Offer(offered: 14.75, km: 4.4, minutes: 22)
            o.platform = .doorDash; o.merchants = ["Lane Cove Chinese Kitchen"]; o.status = .accepted; o.pickup = shops[1].1; o.dropoff = drop.blurred; o.milestones.accepted = now.addingTimeInterval(-380); o.date = now.addingTimeInterval(-400)
            s.journal.offers.append(o); s.lifecycle.began(o, at: now.addingTimeInterval(-380))
        case "live": s.me = Point(lat: -33.8060, lon: 151.1835)
        default: break
        }
        return s
    }
}
#endif
