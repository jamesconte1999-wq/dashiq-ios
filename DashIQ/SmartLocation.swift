import SwiftUI
import CoreLocation
import Combine

enum Moment {
    case start, offer(String), accept(UUID), finish(UUID), waiting
}

struct ZoneUpdate {
    let kind:Moment
    let point:Point
    let date:Date
}

// Background updates are opt-in and run only during a shift. Keep one fix in RAM.
// Only an area label and rounded zone centre can reach the ledger.
final class ShiftLocator:NSObject,ObservableObject,CLLocationManagerDelegate {
    let updates = PassthroughSubject<ZoneUpdate,Never>()
    @Published var status = "Ready for shift"
    @Published var enabled = false
    private let gps = CLLocationManager()
    private var wanted = false
    private var fix:CLLocation?
    private var pending:[(Moment,Date)] = []
    private var lastMove:CLLocation?
    private var retry:DispatchWorkItem?

    override init() {
        super.init()
        gps.delegate = self
        gps.desiredAccuracy = kCLLocationAccuracyHundredMeters
        gps.distanceFilter = 100
        gps.activityType = .otherNavigation
        gps.pausesLocationUpdatesAutomatically = false
        gps.showsBackgroundLocationIndicator = true
    }

    func configure(_ on:Bool) {
        wanted = on
        guard on else { stop(); return }
        switch gps.authorizationStatus {
        case .notDetermined:
            if UIApplication.shared.applicationState == .active { gps.requestWhenInUseAuthorization() }
        case .authorizedWhenInUse,.authorizedAlways:
            guard !enabled else { return }
            guard UIApplication.shared.applicationState == .active else { status = "Open DashIQ to start location"; return }
            gps.allowsBackgroundLocationUpdates = true
            gps.startUpdatingLocation()
            enabled = true
            status = "Finding your area…"
            stamp(.start)
        default:
            stop()
            status = "Location unavailable · select areas manually"
        }
    }

    private func stop() {
        retry?.cancel(); retry = nil
        gps.stopUpdatingLocation()
        gps.allowsBackgroundLocationUpdates = false
        gps.distanceFilter = 100
        pending = []; fix = nil; lastMove = nil
        enabled = false
        status = "Ready for shift"
    }
    func locationManagerDidChangeAuthorization(_ manager:CLLocationManager) {
        if wanted && manager.authorizationStatus != .notDetermined { configure(true) }
    }
    func locationManager(_ manager:CLLocationManager,didFailWithError error:Error) {
        if enabled { status = "Waiting for GPS · check area" }
    }

    var recentPoint:Point? {
        guard enabled,let fix,ZoneMatch.valid(age:Date().timeIntervalSince(fix.timestamp),accuracy:fix.horizontalAccuracy) else { return nil }
        return .from(fix.coordinate)
    }

    func stamp(_ moment:Moment) {
        guard enabled else { return }
        let now = Date()
        if let latest = fix, ZoneMatch.valid(age:now.timeIntervalSince(latest.timestamp),accuracy:latest.horizontalAccuracy) {
            updates.send(ZoneUpdate(kind:moment,point:.from(latest.coordinate),date:now))
            return
        }
        pending.append((moment,now))
        gps.distanceFilter = kCLDistanceFilterNone
        status = "Refreshing location…"
        retry?.cancel()
        let restore = DispatchWorkItem { [weak self] in
            guard let self,self.enabled else { return }
            self.gps.distanceFilter = 100
            if !self.pending.isEmpty { self.pending = []; self.status = "No recent fix · check area" }
        }
        retry = restore
        DispatchQueue.main.asyncAfter(deadline:.now()+12,execute:restore)
    }
    func locationManager(_ manager:CLLocationManager,didUpdateLocations locations:[CLLocation]) {
        guard enabled, let value = locations.last else { return }
        let now = Date()
        guard ZoneMatch.valid(age:now.timeIntervalSince(value.timestamp),accuracy:value.horizontalAccuracy) else {
            status = "Low accuracy · check selected area"; return
        }
        fix = value
        let sent = pending.filter { now.timeIntervalSince($0.1) <= 12 }
        pending = []
        retry?.cancel()
        gps.distanceFilter = 100
        status = "Shift GPS · ±\(Int(value.horizontalAccuracy)) m"
        let position = Point.from(value.coordinate)
        for (moment,time) in sent { updates.send(ZoneUpdate(kind:moment,point:position,date:time)) }
        if sent.isEmpty && (lastMove.map { value.distance(from:$0) > 350 } ?? true) {
            updates.send(ZoneUpdate(kind:.waiting,point:position,date:now))
        }
        if !sent.isEmpty || lastMove == nil || value.distance(from:lastMove ?? value) > 350 { lastMove = value }
    }
}

extension Dashboard {
    var trackingShift:Bool { smartLocation && book.start != nil && book.idle?.paused != true }

    func scanSignal(_ reading:LiveReading) {
        speakLive(reading)
        guard trackingShift, !reading.offer.route.addOn, pending.isEmpty else { return }
        let id = reading.id.uuidString
        var scans = (book.scans ?? []).filter { reading.time.timeIntervalSince($0.time) < 84*86400 }
        guard !scans.contains(where:{ $0.source == id }) else { return }
        scans.append(ScanEvent(source:id,time:reading.time,area:area,platform:reading.offer.platform))
        book.scans = scans
        book.save()
        locator.stamp(.offer(id))
    }

    func recordZone(_ update:ZoneUpdate) {
        guard trackingShift else { return }
        var pins = book.mapPins ?? AreaPin.initial
        let pin = ZoneMatch.match(update.point,pins:pins,current:area)
        var move = false
        switch update.kind {
        case .waiting, .start:
            guard pending.isEmpty else { return }
            // Avoid leaving a line of pins along a route. Follow named areas while
            // waiting and create a new zone only at a shift or offer milestone.
            if case .waiting = update.kind, !pins.contains(where:{ $0.id == pin.id }) { return }
            move = true
        case let .offer(source):
            if let index = book.scans?.firstIndex(where:{ $0.source == source }) { book.scans?[index].area = pin.area }
            if let index = book.offers.firstIndex(where:{ $0.source == source }) { book.offers[index].area = pin.area }
            move = pending.isEmpty
        case let .accept(id):
            guard let index = book.offers.firstIndex(where:{ $0.id == id }) else { return }
            book.offers[index].acceptedArea = pin.area
            if book.offers[index].seenAt == nil { book.offers[index].area = pin.area }
        case let .finish(id):
            guard let index = book.offers.firstIndex(where:{ $0.id == id }) else { return }
            book.offers[index].deliveredArea = pin.area
            move = pending.isEmpty
        }
        if !pins.contains(where:{ $0.id == pin.id }) { pins.append(pin); book.mapPins = pins }
        if move && area != pin.area {
            area = pin.area
            let start = max(book.idle?.since ?? update.date,update.date)
            book.syncIdle(start,area:pin.area)
        }
        book.save()
    }

    var smartControl:some View {
        VStack(alignment:.leading,spacing:6) {
            Toggle("Smart location",isOn:$smartLocation).font(.subheadline.bold())
            Text(smartLocation ? (book.idle?.paused == true ? "Idle paused · shift GPS off" : locator.status) :
                "Optional shift GPS while other apps are open. Saves approximate zones for scans, accepts and completions.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
