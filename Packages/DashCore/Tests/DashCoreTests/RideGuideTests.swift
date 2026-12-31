import Testing
import DashCore

@Test func guideFollowsStreetAndTrimsBehindRider() throws {
    let a = Point.chatswood, b = a.moved(east: 0, north: 150)
    let c = b.moved(east: 120, north: 0)
    let leg = Leg(metres: 270, effort: 300, climb: 7, source: .routed)
    let route = try #require(RideGuide(raw: [a,a,b,c,c], leg: leg))
    let p = route.progress(a.moved(east: 4, north: 100))
    #expect(p.direction == "right")
    #expect(abs(p.ahead - 50) < 2)
    #expect(abs(p.remaining - 174) < 3)
    #expect(route.progress(b.moved(east: 60, north: 0)).direction == nil)
    #expect(route.progress(a.moved(east: -90, north: 60)).gap > 80)
    let reverse = try #require(RideGuide(raw: [c,c,b,a,a], leg: leg))
    #expect(reverse.progress(c).direction == "left")
    #expect(RideGuide(raw: [a,c], leg: leg) == nil)
    #expect(RideGuide(raw: [a,a,b,c,c], leg: .direct(a,c)) == nil)
    #expect(RideGuide(raw: [a,a,b,b.moved(east: 400, north: 0)], leg: leg) == nil)
}
