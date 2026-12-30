import Foundation
import Testing
@testable import DashCore

@Suite struct MigrationTests {
    let now = at("2026-12-30 22:00")

    func fixture(_ name: String) throws -> Data {
        let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")
            ?? Bundle.module.url(forResource: name, withExtension: "json")
        return try Data(contentsOf: try #require(url))
    }

    func id(_ raw: String) -> UUID { UUID(uuidString: raw)! }

    @Test func importsVersion02SnapshotWithoutLoss() throws {
        let j = try #require(Migration.journal(fromLegacy: fixture("v02-snapshot"), now: now))
        #expect(j.schema == Journal.schema)
        #expect(j.offers.map(\.id) == [
            id("A4462840-AC25-4FDD-AB04-0D4A64A20AE2"),
            id("B4462840-AC25-4FDD-AB04-0D4A64A20AE2"),
            id("C4462840-AC25-4FDD-AB04-0D4A64A20AE2")
        ])
        let done = j.offers[0]
        #expect(done.status == .completed && done.pay == 12.5 && done.km == 3.4 && done.minutes == 19)
        #expect(done.offered == 12.5 && done.drops == 1 && done.cost == 0 && done.platform == .doorDash)
        #expect(done.minutesAdvertised && done.merchants.isEmpty && done.trail.map(\.what) == ["Imported from DashIQ 0.3"])
        #expect(j.offers[1].status == .declined && j.offers[1].pay == 7)
        #expect(j.offers[2].status == .accepted && j.offers[2].pay == 9 && j.active?.id == j.offers[2].id)
        #expect(j.shifts.count == 1 && j.shift == nil)
        #expect(j.shifts[0].end == j.offers[2].date)
        let again = try JSONDecoder().decode(Journal.self, from: JSONEncoder().encode(j))
        #expect(again == j)
        #expect(again.offers.map(\.id) == j.offers.map(\.id))
    }

    @Test func importsVersion03LedgerRecordsAndIDs() throws {
        let j = try #require(Migration.journal(fromLegacy: fixture("v03-ledger"), now: now))
        #expect(j.offers.count == 2, "a damaged 0.3 row is skipped, not fatal")
        let done = j.offers[0]
        #expect(done.id == id("D4462840-AC25-4FDD-AB04-0D4A64A20AE2"))
        #expect(done.status == .completed && done.pay == 16.8 && done.offered == 16.8 && done.cost == 0.4 && done.net == done.pay - done.cost)
        #expect(done.merchants == ["I Love Pizza"] && done.area == "Lane Cove" && done.vehicle == "E-bike")
        #expect(done.actualMinutes == 27 && done.waitMinutes == 8 && done.drops == 1 && done.source == "v03-scan-1")
        #expect(done.finished == Date(timeIntervalSinceReferenceDate: 820_128_420))
        #expect(done.platform == .doorDash && done.origin != nil)
        #expect(j.offers[1].id == id("E4462840-AC25-4FDD-AB04-0D4A64A20AE2") && j.offers[1].status == .declined)
        #expect(j.shifts.count == 1 && j.shifts[0].end == Date(timeIntervalSinceReferenceDate: 820_132_000))
        #expect(j.passes.count == 1 && j.passes[0].id == id("F4462840-AC25-4FDD-AB04-0D4A64A20AE2"))
        #expect(j.passes[0].price == 29 && j.passes[0].used == 55 && j.passes[0].hours == 72)
        #expect(j.expenses == [Expense(date: Date(timeIntervalSinceReferenceDate: 820_126_800), amount: 3.5)])
        let again = try JSONDecoder().decode(Journal.self, from: JSONEncoder().encode(j))
        #expect(again.offers.map(\.id) == j.offers.map(\.id) && again.passes.map(\.id) == j.passes.map(\.id))
    }

    @Test func importsBuild15FixtureWithoutLosingHistory() throws {
        let j = try #require(Migration.journal(fromLegacy: fixture("build15-v3"), now: now))
        #expect(j.offers.count == 4, "a damaged Build 15 row is skipped, not fatal")
        #expect(j.offers.map(\.id) == [
            id("04462840-AC25-4FDD-AB04-0D4A64A20AE2"),
            id("14462840-AC25-4FDD-AB04-0D4A64A20AE2"),
            id("24462840-AC25-4FDD-AB04-0D4A64A20AE2"),
            id("34462840-AC25-4FDD-AB04-0D4A64A20AF1")
        ])

        let uber = j.offers[0]
        #expect(uber.status == .completed && uber.pay == 18.4 && uber.offered == 17.9 && uber.platform == .uber)
        #expect(uber.merchants == ["Bento House", "Northside Tea"] && uber.drops == 2 && uber.orders == 2 && uber.pickups == 2)
        #expect(uber.actualMinutes == 29 && uber.waitMinutes == 6 && uber.cost == 0.5 && uber.vehicle == "E-bike")
        #expect(uber.area == "Chatswood" && uber.dropArea == "Artarmon" && uber.source == "s1")
        #expect(uber.date == Date(timeIntervalSinceReferenceDate: 820_220_380), "seenAt becomes the offer date")
        #expect(uber.milestones.accepted == Date(timeIntervalSinceReferenceDate: 820_220_400))
        #expect(uber.origin == Point(lat: -33.797, lon: 151.181))
        #expect(uber.dropoff == Point(lat: -33.80841, lon: 151.18451).blurred)

        #expect(j.offers[1].status == .declined && j.offers[1].platform == .doorDash && j.offers[1].area == "Chatswood")
        #expect(j.offers[2].status == .accepted && !j.offers[2].minutesAdvertised && j.active?.pay == 11)
        #expect(j.offers[3].merchants == ["Woolworths"] && j.offers[3].drops == 3 && j.offers[3].orders == 3)

        #expect(j.waits.count == 2, "an unknown idle area is dropped, known areas become waits")
        #expect(j.waits[0].point == Point(lat: -33.797, lon: 151.181) && j.waits[0].end > j.waits[0].start)
        #expect(j.sightings.count == 1 && j.sightings[0].platform == .doorDash, "a scan already logged as an offer is not imported twice")
        #expect(j.spots.map(\.name) == ["Chatswood", "Lane Cove"])
        #expect(j.places.map(\.name) == ["Bento House"] && j.places[0].point == Point(lat: -33.7955, lon: 151.184))
        #expect(j.passes.count == 1 && j.passes[0].id == id("54462840-AC25-4FDD-AB04-0D4A64A20AE2") && j.passes[0].used == 40)
        #expect(j.expenses.count == 1 && j.expenses[0].amount == 4)
        #expect(j.shifts.count == 2 && j.shift == nil, "a forgotten open shift ends at its last activity")
        #expect(j.shifts[0].start == Date(timeIntervalSinceReferenceDate: 820_216_800))
        #expect(j.shifts[1].end != nil && j.shifts[1].end! < at("2026-12-29 21:00"))

        let encoded = try JSONEncoder().encode(j)
        let again = try JSONDecoder().decode(Journal.self, from: encoded)
        #expect(again.offers.map(\.id) == j.offers.map(\.id))
        #expect(again.passes.map(\.id) == j.passes.map(\.id))
        #expect(again.offers.map(\.pay) == j.offers.map(\.pay))
        #expect(again.schema == 4)
    }

    @Test func keepsALiveBuild15ShiftAndItsOpenWait() throws {
        let j = try #require(Migration.journal(fromLegacy: fixture("build15-open-shift"), now: now))
        #expect(j.offers.count == 1 && j.offers[0].id == id("74462840-AC25-4FDD-AB04-0D4A64A20AE2"))
        #expect(j.shift != nil && j.shifts.last?.end == nil, "a shift with activity in the last half hour stays open")
        #expect(j.sightings.count == 1 && j.sightings[0].platform == .uber)
        #expect(j.waits.contains { $0.start == Date(timeIntervalSinceReferenceDate: 820_320_700) && $0.end == now },
                "waiting that was still open in 0.3 is kept up to the import time")
    }

    @Test func forgottenOpenWaitEndsAtLastActivity() throws {
        var raw = try JSONSerialization.jsonObject(with: fixture("build15-open-shift")) as! [String: Any]
        raw["start"] = 820_216_800
        raw["idle"] = ["since": 820_218_600, "area": "chatswood", "paused": false, "spans": []]
        raw["offers"] = []
        raw["scans"] = []
        let data = try JSONSerialization.data(withJSONObject: raw)
        let j = try #require(Migration.journal(fromLegacy: data, now: now))
        #expect(j.shift == nil, "an idle clock left from yesterday does not keep the shift open")
        #expect(j.shifts.last?.end == Date(timeIntervalSinceReferenceDate: 820_218_600))
        #expect(!j.waits.contains { $0.end == now }, "a forgotten wait is not stretched to the import time")
    }

    @Test func usesAcceptedAndDeliveredAreasWhenAreaIsMissing() throws {
        let j = try #require(Migration.journal(fromLegacy: fixture("build15-accepted-area-only"), now: now))
        #expect(j.offers.count == 1)
        #expect(j.offers[0].id == id("94462840-AC25-4FDD-AB04-0D4A64A20AE2"))
        #expect(j.offers[0].dropArea == "Artarmon")
        #expect(j.offers[0].origin != nil, "acceptedArea still locates the trip when area was never written")
        #expect(j.offers[0].dropoff == Point(lat: -33.80841, lon: 151.18451).blurred)
    }

    @Test func upgradesCurrentJournalAndKeepsIDs() throws {
        let j = try JSONDecoder().decode(Journal.self, from: fixture("journal-schema4"))
        #expect(j.schema == 4)
        #expect(j.offers.count == 1 && j.offers[0].id == id("04462840-AC25-4FDD-AB04-0D4A64A20AE2"))
        #expect(j.offers[0].tip == 1.5 && j.offers[0].merchants == ["Bento House", "Northside Tea"])
        #expect(j.shifts[0].id == id("A5462840-AC25-4FDD-AB04-0D4A64A20AE2") && j.shifts[0].breaks.count == 1)
        #expect(j.spots[0].id == id("B5462840-AC25-4FDD-AB04-0D4A64A20AE2"))
        #expect(j.passes[0].id == id("54462840-AC25-4FDD-AB04-0D4A64A20AE2"))
        #expect(j.alerts[0].id == id("C5462840-AC25-4FDD-AB04-0D4A64A20AE2") && j.alerts[0].kind == .offer)
        #expect(j.places[0].visits == 2 && j.waits[0].watched == true && j.expenses[0].amount == 4)
        let again = try JSONDecoder().decode(Journal.self, from: JSONEncoder().encode(j))
        #expect(again == j)
    }

    @Test func fillsDefaultsWhenAPartialJournalIsUpgraded() throws {
        let j = try JSONDecoder().decode(Journal.self, from: fixture("journal-partial"))
        #expect(j.schema == 4)
        #expect(j.offers.count == 2)
        #expect(j.offers[0].status == .completed && j.offers[0].offered == 15 && j.offers[0].drops == 1)
        #expect(j.offers[0].cost == 0 && j.offers[0].minutesAdvertised && j.offers[0].platform == .doorDash)
        #expect(j.offers[0].merchants.isEmpty && j.offers[0].dropsConfirmed)
        #expect(j.offers[1].id == id("D5462840-AC25-4FDD-AB04-0D4A64A20AE2") && j.offers[1].platform == .unknown)
        #expect(j.shifts.count == 1 && j.shifts[0].breaks.isEmpty && j.shifts[0].end != nil)
        #expect(j.waits.isEmpty && j.alerts.isEmpty && j.passes.isEmpty)
        let encoded = try JSONEncoder().encode(j)
        let again = try JSONDecoder().decode(Journal.self, from: encoded)
        #expect(again.offers[0].id == j.offers[0].id, "a generated offer ID is written back and stays stable")
        #expect(again.shifts[0].id == j.shifts[0].id)
    }

    @Test func recoversReadableRecordsFromADamagedJournal() throws {
        let j = try JSONDecoder().decode(Journal.self, from: fixture("journal-recovery"))
        #expect(j.offers.count == 1 && j.offers[0].pay == 10 && j.offers[0].id == id("04462840-AC25-4FDD-AB04-0D4A64A20AE2"))
        #expect(j.shifts.isEmpty)
        #expect(j.waits.count == 1 && j.places.count == 1 && j.expenses.count == 1)
        #expect(j.spots.map(\.name) == ["Chatswood"])
        #expect(j.passes.map(\.price) == [30])
        #expect(j.alerts.map(\.title) == ["New Order"])
        let again = try JSONDecoder().decode(Journal.self, from: JSONEncoder().encode(j))
        #expect(again.spots.map(\.id) == j.spots.map(\.id) && again.passes.map(\.id) == j.passes.map(\.id) && again.alerts.map(\.id) == j.alerts.map(\.id))
    }

    @Test func rejectsUnreadableLegacyBlobs() {
        #expect(Migration.journal(fromLegacy: Data("nonsense".utf8), now: now) == nil)
        #expect(Migration.journal(fromLegacy: Data(), now: now) == nil)
        #expect(Migration.journal(fromLegacy: Data("{ \"offers\": [".utf8), now: now) == nil)
        #expect(Migration.journal(fromLegacy: Data("[]".utf8), now: now) == nil)
    }

    @Test func missingPreferenceKeysKeepTheirDefaults() throws {
        let p = try JSONDecoder().decode(Preferences.self, from: fixture("preferences-partial"))
        let defaults = Preferences()
        #expect(p.target == 42 && p.speak == false && p.mode == .home)
        #expect(p.minimumPerKM == defaults.minimumPerKM && p.dailyGoal == defaults.dailyGoal)
        #expect(p.speed == defaults.speed && p.pickupWait == defaults.pickupWait)
        #expect(p.speakUpdates == defaults.speakUpdates && p.weather == defaults.weather)
        #expect(p.costPerKM == 0 && p.shiftFee == 0 && p.priorDrops == 0)
    }
}
