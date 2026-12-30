import Foundation
import Testing
@testable import DashCore

@Suite struct JournalTests {
    let now = at("2026-12-30 22:00")

    /// Exactly the JSON that Build 15 writes to UserDefaults under `dashiq.v3`.
    func build15() -> Data {
        let d = at("2026-12-29 18:00").timeIntervalSinceReferenceDate
        return Data("""
        {"offers":[
          {"id":"04462840-AC25-4FDD-AB04-0D4A64A20AE2","date":\(d),"pay":18.4,"km":4.2,"minutes":24,"accepted":true,"completed":true,"venue":"Bento House · Northside Tea",
           "area":"Chatswood","vehicle":"E-bike","cost":0.5,"actual":29,"wait":6,"finished":\(d + 1740),"count":2,"source":"s1","platform":"Uber Eats","orderCount":2,"pickupCount":2,
           "offeredPay":17.9,"timeEstimated":false,"seenAt":\(d - 20),"acceptedArea":"Chatswood","deliveredArea":"Artarmon"},
          {"id":"14462840-AC25-4FDD-AB04-0D4A64A20AE2","date":\(d + 3000),"pay":7,"km":5,"minutes":25,"accepted":false,"completed":false},
          {"id":"24462840-AC25-4FDD-AB04-0D4A64A20AE2","date":\(d + 4000),"pay":11,"km":3,"minutes":18,"accepted":true,"completed":false,"timeEstimated":true},
          {"broken":true}],
         "idle":{"spans":[{"area":"chatswood","start":\(d - 1800),"end":\(d)},{"area":"nowhere","start":\(d),"end":\(d + 60)}],"area":"chatswood","paused":false},
         "mapPins":[{"id":"34462840-AC25-4FDD-AB04-0D4A64A20AE2","area":"Chatswood","location":{"lat":-33.797,"lon":151.181}},
                    {"id":"44462840-AC25-4FDD-AB04-0D4A64A20AE2","area":"Chatswood","location":{"lat":-33.7955,"lon":151.184},"merchant":"Bento House"}],
         "scans":[{"source":"s1","time":\(d - 20),"area":"Chatswood","platform":"Uber Eats"},{"source":"s2","time":\(d - 900),"area":"Chatswood","platform":"DoorDash"}],
         "start":\(d + 2900),"sessions":[{"start":\(d - 3600),"end":\(d + 2000)}],
         "passes":[{"id":"54462840-AC25-4FDD-AB04-0D4A64A20AE2","start":\(d - 7200),"price":30,"allowance":200,"used":40,"hours":72}],
         "expenses":[{"date":\(d),"amount":4}]}
        """.utf8)
    }

    @Test func importsBuild15WithoutLoss() throws {
        let j = Migration.journal(fromLegacy: build15(), now: now)!
        #expect(j.offers.count == 3, "a damaged row is skipped, not fatal")
        let a = j.offers[0]
        #expect(a.status == .completed && a.pay == 18.4 && a.offered == 17.9 && a.platform == .uber && a.drops == 2 && a.pickups == 2)
        #expect(a.merchants == ["Bento House", "Northside Tea"] && a.actualMinutes == 29 && a.waitMinutes == 6 && a.dropArea == "Artarmon")
        #expect(a.origin != nil && a.dropoff != nil && a.id.uuidString.hasPrefix("0446"))
        #expect(j.offers[1].status == .declined && j.offers[1].platform == .doorDash)
        #expect(j.offers[2].status == .accepted && !j.offers[2].minutesAdvertised && j.active?.pay == 11)
        #expect(j.waits.count == 1 && j.sightings.count == 1 && j.passes[0].used == 40 && j.expenses[0].amount == 4)
        #expect(j.spots.map(\.name) == ["Chatswood"] && j.places.map(\.name) == ["Bento House"])
        #expect(j.shifts.count == 2 && j.shift == nil, "a forgotten shift ends at its last activity")
        #expect(j.shifts[1].end! < at("2026-12-29 21:00"))
        let again = try JSONDecoder().decode(Journal.self, from: JSONEncoder().encode(j))
        #expect(again == j)
    }
    @Test func importsVersion02() {
        let old = #"{"offers":[{"id":"04462840-AC25-4FDD-AB04-0D4A64A20AE2","date":0,"pay":10,"km":2,"minutes":15,"accepted":true,"completed":true}]}"#
        let j = Migration.journal(fromLegacy: Data(old.utf8), now: now)!
        #expect(j.offers.count == 1 && j.offers[0].net == 10 && j.offers[0].drops == 1)
        #expect(Migration.journal(fromLegacy: Data("nonsense".utf8)) == nil)
    }
    @Test func oneBadRecordNeverLosesTheRest() throws {
        let j = try JSONDecoder().decode(Journal.self, from: Data(#"{"schema":9,"offers":[{"pay":5,"km":1,"minutes":9,"status":"completed"},{"pay":"x"}],"shifts":"?","future":[1]}"#.utf8))
        #expect(j.offers.count == 1 && j.offers[0].isDone && j.shifts.isEmpty)
    }
    @Test func breaksAreNotOnlineTime() {
        var s = Shift(start: at("2026-12-30 18:00"))
        s.breaks = [DateInterval(start: at("2026-12-30 18:30"), end: at("2026-12-30 18:45"))]
        s.pausedSince = at("2026-12-30 19:50")
        #expect(s.seconds(in: DateInterval(start: at("2026-12-30 00:00"), duration: 86400), now: at("2026-12-30 20:00")) == 95 * 60)
        #expect(s.seconds(in: DateInterval(start: at("2026-12-30 18:40"), end: at("2026-12-30 19:00")), now: at("2026-12-30 20:00")) == 15 * 60)
    }
    @Test func forgottenShiftEndsAtLastActivity() {
        var j = Journal()
        j.shifts = [Shift(start: at("2026-12-30 12:00"))]
        j.waits = [Wait(point: .chatswood, start: at("2026-12-30 12:00"), end: at("2026-12-30 13:10"))]
        let early = j.closeForgottenShift(at("2026-12-30 14:00"))
        #expect(!early && j.shift != nil)
        let late = j.closeForgottenShift(at("2026-12-30 20:00"))
        #expect(late && j.shifts[0].end == at("2026-12-30 13:10"))
        j.shifts = [Shift(start: at("2026-12-30 12:00"))]
        var o = done(10, 20, at: at("2026-12-30 13:00")); o.status = .accepted; j.offers = [o]
        let busy = j.closeForgottenShift(at("2026-12-30 20:00"))
        #expect(!busy, "never closes over an open delivery")
    }
    @Test func addOnExtendsTheTrip() {
        var j = Journal(), o = done(12, 20, at: now), add = LiveOffer()
        let none = j.extendTrip(with: add, at: now)
        o.status = .accepted; j.offers = [o]
        add.pay = 4; add.km = 1.2; add.minutes = 6; add.merchants = ["Friendly Grocer"]; add.addOn = true
        let ok = j.extendTrip(with: add, at: now)
        #expect(!none && ok && j.offers.count == 1 && j.offers[0].pay == 16 && j.offers[0].drops == 2 && j.offers[0].minutes == 26 && j.offers[0].merchants.count == 2)
    }
    @Test func summaryCountsFixedCostsOnce() {
        var j = Journal()
        var s = Shift(start: at("2026-12-30 18:00")); s.end = at("2026-12-30 20:00")
        j.shifts = [s]
        j.passes = [RidePass(start: at("2026-12-30 17:55"), price: 20, allowance: 200, used: 30, hours: 72)]
        j.offers = [done(15, 20, at: at("2026-12-30 18:10")), done(25, 30, at: at("2026-12-30 19:10"))]
        j.waits = [Wait(point: .chatswood, start: at("2026-12-30 18:30"), end: at("2026-12-30 19:10"))]
        let day = DateInterval(start: at("2026-12-30 00:00"), duration: 86400), r = Summary(j, period: day, now: now)
        #expect(r.gross == 40 && r.net == 20 && r.perHour == 10 && r.perTripHour == 48 && abs(r.idleShare! - 1.0 / 3) < 0.001)
        #expect(Summary(j, period: DateInterval(start: at("2026-12-31 00:00"), duration: 86400), now: now).net == 0)
    }
    @Test func passOutlook() {
        var j = Journal(), s = Shift(start: at("2026-12-30 16:00")); s.end = at("2026-12-30 20:00"); j.shifts = [s]
        j.offers = [done(15, 20, at: at("2026-12-30 18:10"))]
        let o = PassOutlook(RidePass(start: at("2026-12-30 16:00"), price: 40, allowance: 200, used: 120, hours: 72), journal: j, now: at("2026-12-30 20:00"))
        #expect(o.minutesLeft == 80 && o.toBreakEven == 25 && o.burn == 30 && o.runsOut != nil && o.costPerDrop == 40)
    }
    @Test func learnsPlacesByVisiting() {
        var j = Journal()
        j.learn("I Love Pizza", at: Point(lat: -33.8230, lon: 151.1950)); j.learn("I Love Pizza", at: Point(lat: -33.8232, lon: 151.1952)); j.learn("I Love Pizza", at: Point(lat: -33.70, lon: 151.10))
        #expect(j.places.count == 2 && j.places[0].visits == 2)
        #expect(j.learned("I love pizza!", near: .chatswood)!.source == .learned)
        #expect(j.learned("Thai Pothong", near: .chatswood) == nil)
    }
    @Test func csvIsSafeForSpreadsheets() {
        var j = Journal(), o = done(15, 20, at: at("2026-12-30 18:10")); o.merchants = ["Bob \"The Grill\", Ryde"]; j.offers = [o]
        let lines = Export.csv(j).split(separator: "\n")
        #expect(lines.count == 2 && lines[1].contains("\"Bob \"\"The Grill\"\", Ryde\"") && lines[1].hasPrefix("2026-12-30T18:10:00+11:00"))
    }
    @Test func findingsNeedEnoughData() {
        #expect(Insights.findings(Journal(), now: now).isEmpty)
        var j = Journal()
        for i in 1...6 { j.offers.append(done(12, 20, at: now.addingTimeInterval(Double(-i) * 86400), actual: 27, wait: 14, merchant: "Slow Wok")) }
        let f = Insights.findings(j, now: now)
        #expect(f.contains { $0.title == "Slow Wok keeps you waiting" } && f.contains { $0.title.contains("over the estimate") })
    }
}

@Suite struct AlertTests {
    let now = at("2026-12-30 18:30")
    @Test func classifiesConservatively() {
        // "Tap to view" is a synthetic test string, not collected Dasher wording.
        #expect(DriverAlert.classify("New Order\nTap to view") == .offer)
        #expect(DriverAlert.classify("Delivery request nearby") == .offer)
        #expect(DriverAlert.classify("Peak pay +$3 in Chatswood tonight") == .promotion)
        #expect(DriverAlert.classify("Your customer sent a message") == .delivery)
        #expect(DriverAlert.classify("Hello") == .other)
    }
    @Test func gatesAppSwitching() {
        func a(_ t: String) -> DriverAlert { DriverAlert(at: now, platform: .doorDash, title: t, body: "") }
        #expect(AlertAdvice.shouldOpenDriver(a("New Order"), onShift: true, busy: false))
        #expect(!AlertAdvice.shouldOpenDriver(a("New Order"), onShift: false, busy: false), "off shift nothing should jump to the front")
        #expect(!AlertAdvice.shouldOpenDriver(a("Peak pay +$3"), onShift: true, busy: false))
        #expect(AlertAdvice.shouldOpenDriver(a("Something new"), onShift: true, busy: false), "unknown wording must not lose an order")
    }
    @Test func removesPersonalDetails() {
        let a = DriverAlert(at: now, platform: .doorDash, title: "Customer", body: "Call 0412 345 678 at 12/45 Example Street please")
        #expect(!a.body.contains("0412") && !a.body.contains("Example Street"))
    }
    @Test func suggestsTheExactFilter() {
        let list = (0..<3).map { DriverAlert(at: now.addingTimeInterval(Double($0)), platform: .doorDash, title: "New Order", body: "Offer \($0)") }
        #expect(AlertAdvice.filterSuggestion(list, platform: .doorDash)?.text == "New Order")
        #expect(AlertAdvice.filterSuggestion(Array(list.prefix(1)), platform: .doorDash) == nil)
    }
}

@Suite struct WeatherTests {
    let now = at("2026-12-30 18:30")
    @Test func decodesOpenMeteo() throws {
        let t = now.timeIntervalSince1970
        let json = """
        {"current":{"time":\(t),"temperature_2m":24.6,"relative_humidity_2m":71,"apparent_temperature":35.2,"precipitation":0.0,"weather_code":2,"wind_speed_10m":18.4,"wind_gusts_10m":38.2,"wind_direction_10m":140,"is_day":1},
         "hourly":{"time":[\(t - 1800),\(t + 1800),\(t + 5400)],"temperature_2m":[25,24,23],"precipitation_probability":[5,20,75],"precipitation":[0,0,1.2],"wind_speed_10m":[18,20,22],"wind_gusts_10m":[38,41,55],"uv_index":[9,1,0]},
         "daily":{"sunset":[\(t + 2400)]}}
        """
        let s = try SkyDecoder.openMeteo(Data(json.utf8), at: .chatswood, now: now)
        #expect(s.temperature == 24.6 && s.humidity == 71 && s.hours.count == 3 && s.source == .openMeteo)
        let n = s.notices(now).map(\.text)
        #expect(n.contains { $0.hasPrefix("Rain likely from 8:00") } && n.contains { $0.hasPrefix("Gusts to 55") } && n.contains { $0.hasPrefix("Feels like 35") } && n.contains { $0.contains("Sunset") }, "\(n)")
        #expect(s.slowdown == 1)
        let url = SkyDecoder.openMeteoURL(Point(lat: -33.81234, lon: 151.17891)).absoluteString
        #expect(url.contains("latitude=-33.81&longitude=151.18&"), "only a rounded position leaves the phone")
    }
    @Test func decodesMetNorwayFallback() throws {
        let json = #"{"properties":{"timeseries":[{"time":"2026-12-30T07:00:00Z","data":{"instant":{"details":{"air_temperature":23.1,"wind_speed":10,"relative_humidity":60}},"next_1_hours":{"summary":{"symbol_code":"rain_day"},"details":{"precipitation_amount":2.4}}}}]}}"#
        let s = try SkyDecoder.metNorway(Data(json.utf8), at: .chatswood, now: now)
        #expect(s.wind == 36 && s.rain == 2.4 && s.isDay && s.slowdown > 1.1 && s.source == .metNorway)
        #expect(s.notices(now).first?.serious == true)
    }
}
