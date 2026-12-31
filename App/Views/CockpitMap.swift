import DashCore
import MapKit
import SwiftUI

extension Point {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
    init(_ c: CLLocationCoordinate2D) { self.init(lat: c.latitude, lon: c.longitude) }
}

struct CockpitMap: View {
    @Environment(AppModel.self) private var model
    @Binding var follow: Bool
    var recentre: Int
    @State private var camera = MapCameraPosition.region(MKCoordinateRegion(center: Point.chatswood.coordinate, latitudinalMeters: 5200, longitudinalMeters: 5200))
    @State private var span = 0.05
    @State private var tripPath: [Point] = []
    @State private var ownMove = Date.distantPast

    var body: some View {
        let card = model.trip == nil ? model.visibleCards.last : nil
        Map(position: $camera, interactionModes: [.pan, .zoom, .rotate]) {
            ForEach(model.heat) { c in
                MapPolygon(coordinates: c.cell.corners.map(\.coordinate))
                    .foregroundStyle(tint(c).opacity(0.10 + 0.38 * min(1, c.level)))
                    .stroke(tint(c).opacity(c.evidence == .pattern ? 0.35 : 0.8), style: StrokeStyle(lineWidth: c.evidence == .pattern ? 1 : 1.5, dash: c.evidence == .pattern ? [4, 4] : []))
                if span < 0.06, c.level > 0.25, card == nil, model.trip == nil {
                    Annotation("", coordinate: c.cell.centre.coordinate) { Text(c.label).font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(Ink.text).shadow(color: Ink.base, radius: 3).allowsHitTesting(false) }
                }
            }
            if let card, let picture = card.picture { offerMarks(card.offer, picture) }
            else if let ride = model.ride {
                if ride.ready, let p = ride.progress {
                    line(p.line, Ink.lime)
                    if let bend = p.bend, p.ahead <= 300 {
                        Annotation("Bend", coordinate: bend.coordinate) { Pin(symbol: p.direction == "left" ? "arrow.turn.up.left" : "arrow.turn.up.right", tint: Ink.sky) }
                    }
                }
                Annotation(ride.name, coordinate: ride.destination.coordinate) { Pin(symbol: "flag.fill", tint: Ink.lime) }
            }
            else if let trip = model.trip { tripMarks(trip) }
            else if let advice = model.advice, advice.kind == .move, let to = advice.place {
                line(model.guide, Ink.lime)
                Annotation(to.name, coordinate: to.point.coordinate) { Pin(symbol: "arrow.up.right", tint: Ink.lime) }
            }
            if let home = model.home, model.preferences.mode == .home || !model.onShift { Annotation("Home", coordinate: home.coordinate) { Pin(symbol: "house.fill", tint: Ink.sky) } }
            if model.isDemo, let me = model.me { Annotation("", coordinate: me.coordinate) { Circle().fill(.blue).stroke(.white, lineWidth: 3).frame(width: 20, height: 20).shadow(radius: 4) } } else { UserAnnotation() }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .including([.restaurant, .cafe, .bakery, .foodMarket])))
        .mapControlVisibility(.hidden)
        .safeAreaPadding(.top, 78).safeAreaPadding(.bottom, model.visibleCards.isEmpty ? 330 : 430)
        .onMapCameraChange(frequency: .onEnd) { c in
            span = c.region.span.latitudeDelta
            if Date().timeIntervalSince(ownMove) > 1.2 { follow = false }
        }
        .onAppear { frame() }
        .onChange(of: model.ride?.destination) { follow = true; frame(force: true) }
        .onChange(of: recentre) { frame(force: true) }
        .onChange(of: model.me) { if follow { frame() } }
        .onChange(of: card?.picture) { if card != nil || follow { frame() } }
        .onChange(of: model.advice?.place) { if follow { frame() } }
        .task(id: "\(model.trip?.id.uuidString ?? "")\(model.lifecycle.stage.rawValue)\(model.trip?.pickup?.lat ?? 0)") { await loadTrip(); if model.trip != nil, follow { frame() } }
    }

    private func tint(_ c: HeatCell) -> Color { model.layer == .demand ? Ink.lime : model.layer == .earnings ? Ink.amber : Ink.sky }

    @MapContentBuilder private func line(_ path: [Point], _ colour: Color) -> some MapContent {
        if path.count > 1 {
            MapPolyline(coordinates: path.map(\.coordinate)).stroke(Ink.base.opacity(0.8), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
            MapPolyline(coordinates: path.map(\.coordinate)).stroke(colour, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        }
    }
    @MapContentBuilder private func offerMarks(_ offer: LiveOffer, _ picture: Analyst.Picture) -> some MapContent {
        if let me = model.me, let first = picture.pickups.first { line(model.analyst.router.path(me, first.point), picture.assessment.verdict.tint) }
        if let end = picture.belief.centre, picture.belief.isPrecise {
            if let last = picture.pickups.last { line(model.analyst.router.path(last.point, end), picture.assessment.verdict.tint.opacity(0.7)) }
            MapCircle(center: end.coordinate, radius: max(120, picture.belief.radius)).foregroundStyle(Ink.sky.opacity(0.22)).stroke(Ink.sky, lineWidth: 2)
            Annotation("Likely drop", coordinate: end.coordinate) { Pin(symbol: "person.fill", tint: Ink.sky) }
        } else {
            // A ring of possible drops is drawn as many faint dots, never as one confident pin.
            ForEach(Array(picture.belief.samples.enumerated()), id: \.offset) { MapCircle(center: $0.element.point.coordinate, radius: 130).foregroundStyle(Ink.sky.opacity(0.22)) }
        }
        ForEach(Array(picture.pickups.enumerated()), id: \.offset) { p in Annotation(p.element.name, coordinate: p.element.point.coordinate) { Pin(symbol: "bag.fill", tint: picture.assessment.verdict.tint) } }
    }
    @MapContentBuilder private func tripMarks(_ trip: Offer) -> some MapContent {
        line(tripPath, Ink.lime)
        if let p = trip.pickup { Annotation(trip.merchants.first ?? "Pickup", coordinate: p.coordinate) { Pin(symbol: "bag.fill", tint: Ink.lime) } }
        if let d = trip.dropoff { MapCircle(center: d.coordinate, radius: 220).foregroundStyle(Ink.sky.opacity(0.22)).stroke(Ink.sky, lineWidth: 2) }
    }
    private func loadTrip() async {
        guard let trip = model.trip, let me = model.me else { tripPath = []; return }
        let to = model.lifecycle.stage == .toPickup ? trip.pickup : trip.dropoff, router = model.analyst.router
        guard let to else { tripPath = []; return }
        tripPath = await Task.detached { router.field(me)?.path(to) ?? [] }.value
    }

    /// Frames whatever the current card is about. Panning by hand pauses this until the location button is tapped.
    private func frame(force: Bool = false) {
        var points = [model.me].compactMap { $0 }
        if let picture = model.trip == nil ? model.visibleCards.last?.picture : nil {
            points += picture.pickups.map(\.point)
            if picture.belief.isPrecise, let end = picture.belief.centre { points.append(end) }
        } else if model.ride != nil, let here = model.me {
            ownMove = Date()
            withAnimation(.easeInOut(duration: 0.5)) {
                camera = .region(MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 620, longitudinalMeters: 540))
            }
            return
        } else if let trip = model.trip { points += [model.lifecycle.stage == .toPickup ? trip.pickup : nil, trip.dropoff].compactMap { $0 } }
        else if let to = model.advice?.place { points.append(to.point) }
        guard let first = points.first else { return }
        ownMove = Date()
        let lat = points.map(\.lat), lon = points.map(\.lon)
        let centre = points.count == 1 ? first : Point(lat: (lat.min()! + lat.max()!) / 2, lon: (lon.min()! + lon.max()!) / 2)
        let tall = max(2600, (lat.max()! - lat.min()!) * 111_000 * 1.9), wide = max(2000, (lon.max()! - lon.min()!) * 92_000 * 1.7)
        withAnimation(.easeInOut(duration: 0.7)) { camera = .region(MKCoordinateRegion(center: centre.coordinate, latitudinalMeters: tall, longitudinalMeters: wide)) }
    }
}

struct Pin: View {
    var symbol: String, tint: Color
    var body: some View {
        Image(systemName: symbol).font(.system(size: 15, weight: .heavy)).foregroundStyle(Ink.base).frame(width: 36, height: 36)
            .background(tint, in: .circle).overlay { Circle().stroke(Ink.base, lineWidth: 3) }.shadow(color: .black.opacity(0.4), radius: 5, y: 2)
    }
}
