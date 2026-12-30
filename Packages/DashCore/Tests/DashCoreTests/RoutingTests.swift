import Foundation
import Testing
@testable import DashCore

/// Public landmarks and OSM bike-router distances. No rider or customer positions.
@Suite struct RoutingTests {
    let graph = CycleGraph.bundled!

    /// Independent cycling distances from the OpenStreetMap bike router, 30 December 2026.
    /// DashIQ prefers quieter streets, so a routed leg may be longer than the shortest OSM ride.
    @Test(arguments: [
        (Point(lat: -33.7974, lon: 151.1810), Point(lat: -33.8155, lon: 151.1665), 3.185, "Chatswood station to Lane Cove"),
        (Point(lat: -33.8155, lon: 151.1665), Point(lat: -33.8090, lon: 151.1850), 2.459, "Lane Cove to Artarmon"),
        (Point(lat: -33.7974, lon: 151.1810), Point(lat: -33.8395, lon: 151.2085), 6.712, "Chatswood station to Neutral Bay"),
        (Point.chatswood, Point(lat: -33.8234, lon: 151.1947), 4.483, "Chatswood to St Leonards"),
        (Point.chatswood, Point(lat: -33.8400, lon: 151.2070), 6.993, "Chatswood to North Sydney"),
        (Point(lat: -33.8155, lon: 151.1665), Point(lat: -33.8260, lon: 151.2010), 4.369, "Lane Cove to Crows Nest"),
        (Point(lat: -33.7935, lon: 151.1555), Point(lat: -33.7974, lon: 151.1810), 2.815, "Fullers Bridge to Chatswood station"),
        (Point(lat: -33.8088, lon: 151.1850), Point.chatswood, 2.027, "Artarmon to Chatswood"),
    ])
    func agreesWithIndependentBikeRouters(_ a: Point, _ b: Point, _ km: Double, _ name: String) {
        let leg = shared.leg(a, b)
        let crow = a.km(to: b)
        #expect(leg.source == .routed, "\(name) should stay on the bundled graph")
        #expect(leg.km + 0.02 >= crow, "\(name) routed \(leg.km) shorter than crow \(crow)")
        #expect(leg.km / km < 1.25, "\(name) \(leg.km) against independent \(km)")
        #expect(leg.km / km > 0.80, "\(name) \(leg.km) against independent \(km)")
        #expect(leg.effort + 1 >= leg.metres, "\(name) effort \(leg.effort) below ground distance \(leg.metres)")
    }

    @Test func nearestJunctionIsTheTrueNearest() {
        let samples = [
            Point.chatswood,
            Point(lat: -33.7974, lon: 151.1810),
            Point(lat: -33.8155, lon: 151.1665),
            Point(lat: -33.7935, lon: 151.1555),
            Point(lat: -33.8330, lon: 151.1250),
            Point(lat: -33.8000, lon: 151.1460),
            Point(lat: -33.8300, lon: 151.1400),
            Point(lat: -33.7850, lon: 151.0800),
            Point(lat: -33.7580, lon: 151.2150),
            Point(lat: -33.8120, lon: 151.2450),
            Point(lat: -33.8600, lon: 151.2120),
        ]
        for p in samples {
            guard let snapped = graph.nearest(p) else {
                Issue.record("expected a junction near \(p)")
                continue
            }
            let reported = p.km(to: graph.points[snapped])
            var best = reported
            for q in graph.points {
                let d = p.km(to: q)
                if d < best { best = d }
            }
            #expect(reported <= best + 1e-9, "\(p) snapped \(reported) km away, true nearest \(best) km")
            #expect(reported < 0.45)
        }
    }

    @Test func nearbyPointsThatShareAnOldCacheCellStayIndependent() {
        // These public coordinates fall in one former 1/2500-degree cache cell but snap to different junctions.
        let a = Point(lat: -33.85000, lon: 151.21200)
        let b = Point(lat: -33.85015, lon: 151.21200)
        let dest = Point.chatswood
        #expect(graph.nearest(a) != graph.nearest(b))
        let router = Router()
        let first = router.leg(a, dest)
        let second = router.leg(b, dest)
        let fresh = Router().leg(b, dest)
        #expect(first.source == .routed && second.source == .routed)
        #expect(second == fresh, "cached \(second) fresh \(fresh)")
        #expect(abs(second.metres - first.metres) < 400, "nearby starts diverged: \(first.metres) vs \(second.metres)")
    }

    @Test func inboundLegMatchesAFreshOutboundRide() {
        let pairs = [
            (Point(lat: -33.8100, lon: 151.1800), Point.chatswood),
            (Point(lat: -33.8155, lon: 151.1665), Point(lat: -33.7974, lon: 151.1810)),
            (Point(lat: -33.7935, lon: 151.1555), Point(lat: -33.7974, lon: 151.1810)),
        ]
        for (a, b) in pairs {
            let outbound = shared.leg(a, b)
            let inbound = shared.legHome(a, home: b)
            #expect(outbound.source == .routed && inbound.source == .routed)
            #expect(abs(outbound.metres - inbound.metres) < 80, "metres \(outbound.metres) vs \(inbound.metres)")
            #expect(abs(outbound.effort - inbound.effort) < 80, "effort \(outbound.effort) vs \(inbound.effort)")
            #expect(abs(outbound.climb - inbound.climb) < 8, "climb \(outbound.climb) vs \(inbound.climb)")
        }
    }

    @Test func climbAndEffortRiseFromTheRiverToTheRidge() {
        let river = Point(lat: -33.7935, lon: 151.1555)
        let station = Point(lat: -33.7974, lon: 151.1810)
        let up = shared.leg(river, station)
        let down = shared.leg(station, river)
        #expect(up.source == .routed && down.source == .routed)
        #expect(up.climb > 80, "up climb \(up.climb)")
        #expect(down.climb < up.climb * 0.4, "down climb \(down.climb) up \(up.climb)")
        #expect(up.effort > down.effort * 1.2, "up effort \(up.effort) down \(down.effort)")
        #expect(up.minutes(speed: 18) > down.minutes(speed: 18) * 1.2)
        #expect(up.metres > 2000 && down.metres > 2000)
    }

    @Test func drawnPathStaysContinuousAndAgreesWithTheLeg() {
        let pairs = [
            (Point.chatswood, Point(lat: -33.8155, lon: 151.1665)),
            (Point(lat: -33.7974, lon: 151.1810), Point(lat: -33.8395, lon: 151.2085)),
            (Point(lat: -33.7935, lon: 151.1555), Point.chatswood),
        ]
        for (a, b) in pairs {
            let path = shared.path(a, b)
            let leg = shared.leg(a, b)
            #expect(path.count > 8)
            #expect(path.first!.km(to: a) < 0.01 && path.last!.km(to: b) < 0.01)
            #expect(zip(path, path.dropFirst()).allSatisfy { $0.km(to: $1) < 0.4 })
            let drawn = zip(path, path.dropFirst()).reduce(0.0) { $0 + $1.0.km(to: $1.1) }
            #expect(abs(drawn - leg.km) < 0.35, "drawn \(drawn) measured \(leg.km)")
            let home = shared.field(b, inbound: true)!.path(a)
            #expect(home.first!.km(to: a) < 0.01 && home.last!.km(to: b) < 0.01)
        }
    }

    @Test func samePlaceIsOnlyTheSnapThereAndBack() {
        let here = Point.chatswood
        let leg = shared.leg(here, here)
        let snap = here.km(to: graph.points[graph.nearest(here)!])
        #expect(leg.source == .routed)
        #expect(leg.metres < 250, "same-place leg \(leg.metres) m")
        #expect(abs(leg.metres - snap * 2400) < 2, "same-place \(leg.metres) vs snap \(snap * 2400)")
        #expect(leg.climb == 0)
    }

    @Test func shortHopIsRoutedAndLongerThanTheCrowFlight() {
        let a = Point.chatswood
        let b = a.moved(east: 180, north: 40)
        let leg = shared.leg(a, b)
        #expect(leg.source == .routed)
        #expect(leg.km + 0.01 >= a.km(to: b))
        #expect(leg.km < 1.2, "short hop blew up to \(leg.km) km")
    }

    @Test func farOffMapAndFarHarbourStayEstimated() {
        let off = [
            Point(lat: -33.8688, lon: 151.2093), // Sydney CBD, south of the bundled graph
            Point(lat: -33.8150, lon: 151.0010), // Parramatta
            Point(lat: -33.7040, lon: 151.0990), // Hornsby
            Point(lat: -33.7970, lon: 151.2880), // Manly
        ]
        for p in off {
            #expect(graph.nearest(p) == nil, "\(p) should be off the map")
            let leg = shared.leg(.chatswood, p)
            #expect(leg.source == .estimated)
            #expect(abs(leg.metres - Point.chatswood.km(to: p) * 1350) < 1)
            #expect(shared.path(.chatswood, p) == [.chatswood, p])
        }
    }

    @Test func repeatedQueriesAreStable() {
        let a = Point(lat: -33.7974, lon: 151.1810)
        let b = Point(lat: -33.8155, lon: 151.1665)
        let first = shared.leg(a, b)
        for _ in 0..<4 { #expect(shared.leg(a, b) == first) }
        #expect(shared.legHome(a, home: b).source == .routed)
    }

    @Test func missingGraphFallsBackToTheDirectEstimate() {
        let router = Router(graph: nil)
        let a = Point.chatswood, b = Point(lat: -33.8155, lon: 151.1665)
        #expect(!router.isReady)
        #expect(router.leg(a, b) == .direct(a, b))
        #expect(router.path(a, b) == [a, b])
    }
}
