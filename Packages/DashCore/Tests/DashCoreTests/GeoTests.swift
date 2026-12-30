import Foundation
import Testing
@testable import DashCore

@Suite struct GeoTests {
    @Test func bundledDataLoads() {
        #expect(CycleGraph.bundled!.count > 20_000)
        #expect(Gazetteer.bundled.merchants.count > 1500 && Gazetteer.bundled.suburbs.contains { $0.name == "Artarmon" })
    }
    /// Distances fetched from the OpenStreetMap community cycling router on 30 December 2026.
    @Test(arguments: [
        (Point(lat: -33.797, lon: 151.181), Point(lat: -33.8155, lon: 151.1665), 3.185),
        (Point(lat: -33.8155, lon: 151.1665), Point(lat: -33.809, lon: 151.185), 2.459),
        (Point(lat: -33.797, lon: 151.181), Point(lat: -33.8395, lon: 151.2085), 6.712),
    ])
    func agreesWithAnIndependentRouter(_ a: Point, _ b: Point, _ km: Double) {
        let leg = shared.leg(a, b)
        #expect(leg.source == .routed && abs(leg.km - km) / km < 0.2, "\(leg.km) against \(km)")
    }
    @Test func uphillTakesLongerThanDownhill() {
        // Lane Cove River at Fullers Bridge up to Chatswood station: about 90 m of climbing.
        let river = Point(lat: -33.7935, lon: 151.1555), station = Point(lat: -33.7974, lon: 151.1810)
        let up = shared.leg(river, station), down = shared.leg(station, river)
        #expect(up.climb > 60 && up.minutes(speed: 18) > down.minutes(speed: 18) * 1.25, "up \(up), down \(down)")
    }
    @Test func pathFollowsStreetsInOrder() {
        let a = Point.chatswood, b = Point(lat: -33.8155, lon: 151.1665)
        let path = shared.path(a, b)
        #expect(path.count > 20 && path.first!.km(to: a) < 0.01 && path.last!.km(to: b) < 0.01)
        let length = zip(path, path.dropFirst()).reduce(0) { $0 + $1.0.km(to: $1.1) }
        #expect(abs(length - shared.leg(a, b).km) < 0.35, "drawn \(length), measured \(shared.leg(a, b).km)")
        #expect(zip(path, path.dropFirst()).allSatisfy { $0.km(to: $1) < 0.4 })
        let home = shared.field(b, inbound: true)!.path(a)
        #expect(home.first!.km(to: a) < 0.01 && home.last!.km(to: b) < 0.01 && zip(home, home.dropFirst()).allSatisfy { $0.km(to: $1) < 0.4 })
    }
    @Test func inboundMatchesOutbound() {
        let a = Point(lat: -33.81, lon: 151.18), b = Point.chatswood
        #expect(abs(shared.legHome(a, home: b).effort - shared.leg(a, b).effort) < 150)
    }
    @Test func offTheMapFallsBackHonestly() {
        #expect(shared.leg(.chatswood, Point(lat: -33.95, lon: 151.18)).source == .estimated)
    }
    @Test func routingIsFastEnoughToRunOnEveryOffer() {
        let start = Date()
        for i in 0..<5 { _ = CycleGraph.bundled!.field(Point(lat: -33.80 - Double(i) * 0.004, lon: 151.18)) }
        #expect(Date().timeIntervalSince(start) < 6, "debug build budget")
    }
    @Test func merchantsResolveToTheNearestBranch() {
        let g = Gazetteer.bundled
        let north = g.merchant("Guzman y Gomez", near: .chatswood)!, lane = g.merchant("Guzman y Gomez", near: Point(lat: -33.8155, lon: 151.1665))!
        #expect(north.point.km(to: .chatswood) < 1 && lane.point.km(to: Point(lat: -33.8155, lon: 151.1665)) < 1)
        #expect(g.merchant("Zzyzx Imaginary Dining", near: .chatswood) == nil)
        #expect(g.merchant("Woolworths", near: .chatswood, address: "Lane Cove")!.point.km(to: Point(lat: -33.8155, lon: 151.1665)) < 1.5)
    }
    @Test func nameMatchingToleratesOCR() {
        #expect(Names.similarity("Lane Cove Chinese Kitchen", "Lane Cove Chinese Kitchcn") > 0.85)
        #expect(Names.similarity("I Love Pizza", "Pizza Hut") < 0.7)
        #expect(Names.similarity("McDonald's", "McDonalds") == 1)
    }
    @Test func customerPositionsAreBlurred() {
        let p = Point(lat: -33.81234, lon: 151.17891)
        #expect(p.blurred != p && p.km(to: p.blurred) < 0.2 && p.coarse.km(to: p) < 0.8)
    }
}
