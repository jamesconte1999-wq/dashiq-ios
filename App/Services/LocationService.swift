import CoreLocation
import DashCore
import Observation
import UIKit

@MainActor @Observable final class LocationService: NSObject, CLLocationManagerDelegate {
    enum Status: Equatable { case off, searching, live(Int), denied }
    private(set) var status = Status.off
    private(set) var point: Point?
    private(set) var speed: Double?
    private(set) var fixed: Date?
    var onMove: ((Point, Double?) -> Void)?
    private let manager = CLLocationManager()
    private var wanted = false
    private var precise = false
    private var background = false

    override init() {
        super.init()
        manager.delegate = self
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = true
    }

    /// Precise while a trip is running so arrival can be detected. Relaxed while waiting to save battery.
    func configure(on: Bool, precise: Bool, background: Bool) {
        wanted = on; self.precise = precise; self.background = background
        guard on else { manager.stopUpdatingLocation(); manager.allowsBackgroundLocationUpdates = false; status = .off; return }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.desiredAccuracy = precise ? kCLLocationAccuracyNearestTenMeters : kCLLocationAccuracyHundredMeters
            manager.distanceFilter = precise ? 15 : 50
            // iOS only allows this to be switched on while the app is visible.
            if background, UIApplication.shared.applicationState == .active { manager.allowsBackgroundLocationUpdates = true }
            if !background { manager.allowsBackgroundLocationUpdates = false }
            manager.startUpdatingLocation()
            if point == nil { status = .searching }
        default: status = .denied
        }
    }
    var recent: Point? { fixed.flatMap { Date().timeIntervalSince($0) < 900 ? point : nil } }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { if wanted { configure(on: true, precise: precise, background: background) } }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last, l.horizontalAccuracy >= 0, l.horizontalAccuracy < 250, abs(l.timestamp.timeIntervalSinceNow) < 90 else { return }
        MainActor.assumeIsolated {
            let p = Point(lat: l.coordinate.latitude, lon: l.coordinate.longitude), v = l.speed >= 0 ? l.speed : nil
            point = p; speed = v; fixed = l.timestamp
            status = .live(Int(l.horizontalAccuracy))
            onMove?(p, v)
        }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    #if DEBUG || targetEnvironment(simulator)
    func pretend(_ p: Point) { point = p; fixed = Date(); status = .live(8); speed = 0 }
    #endif
}
