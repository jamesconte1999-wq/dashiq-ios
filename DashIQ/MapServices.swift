import SwiftUI
import CoreLocation
import MapKit

extension Point {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude:lat,longitude:lon) }
    static func from(_ point:CLLocationCoordinate2D) -> Point { Point(lat:point.latitude,lon:point.longitude) }
    var camera:MapCameraPosition {
        .region(MKCoordinateRegion(center:coordinate,latitudinalMeters:2800,longitudinalMeters:2800))
    }
}

final class OneFix:NSObject,ObservableObject,CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    @Published var point:Point?
    @Published var message = ""
    private var requested = false
    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }
    func locate() {
        requested = true
        message = "Finding you…"
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse,.authorizedAlways: manager.requestLocation()
        default: requested = false; message = "Location unavailable. Pan the map or search instead."
        }
    }
    func locationManagerDidChangeAuthorization(_ manager:CLLocationManager) {
        if requested && manager.authorizationStatus != .notDetermined { locate() }
    }
    func locationManager(_ manager:CLLocationManager,didUpdateLocations locations:[CLLocation]) {
        requested = false
        guard let value = locations.last, value.horizontalAccuracy >= 0, abs(value.timestamp.timeIntervalSinceNow) < 120 else {
            message = "No recent fix. Try Locate again."; return
        }
        point = .from(value.coordinate)
        message = "Approx. ±\(Int(value.horizontalAccuracy)) m · select a waiting area to log there."
    }
    func locationManager(_ manager:CLLocationManager,didFailWithError error:Error) {
        requested = false
        message = "Couldn’t get a fix. Pan or search instead."
    }
}

@MainActor final class SkyReport:ObservableObject {
    @Published var sample:LocalForecast.Sample?
    @Published var status = ""
    private var cache:[String:(Date,LocalForecast)] = [:]
    func load(_ whereAt:Point, enabled:Bool) async {
        sample = nil
        status = ""
        guard enabled else { return }
        let p = whereAt.coarse
        let key = "lat=\(p.lat)&lon=\(p.lon)"
        let now = Date()
        if let (until,forecast) = cache[key],until > now,let value = forecast.current(now) {
            sample = value; return
        }
        guard let url = URL(string:"https://api.met.no/weatherapi/locationforecast/2.0/compact?"+key) else { return }
        var request = URLRequest(url:url,timeoutInterval:12)
        request.setValue("DashIQ/0.3 (https://github.com/jamesconte1999-wq/dashiq-ios)",forHTTPHeaderField:"User-Agent")
        status = "Updating weather…"
        do {
            let (data,response) = try await URLSession.shared.data(for:request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse,(200...299).contains(http.statusCode) else { throw URLError(.badServerResponse) }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let forecast = try decoder.decode(LocalForecast.self,from:data)
            guard let value = forecast.current(Date()) else { throw URLError(.badServerResponse) }
            let parser = DateFormatter()
            parser.locale = Locale(identifier:"en_US_POSIX")
            parser.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss zzz"
            let expires = http.value(forHTTPHeaderField:"Expires").flatMap { parser.date(from:$0) }
            cache[key] = (max(expires ?? now,now.addingTimeInterval(900)),forecast)
            sample = value
            status = ""
        } catch {
            if !Task.isCancelled { status = "Weather unavailable. Check connectivity and retry." }
        }
    }
}

struct AreaWeather:View {
    let pin:AreaPin
    @StateObject private var weather = SkyReport()
    @AppStorage("weatherEnabled") var enabled = false
    @State private var revision = 0
    @Environment(\.scenePhase) private var phase
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            Toggle("Weather · \(pin.area)",isOn:$enabled).font(.subheadline.bold())
            if enabled {
                if let value = weather.sample {
                    HStack {
                        stat("Temperature","\(Int(value.temperature.rounded())) °C")
                        stat("Wind","\(Int(value.wind.rounded())) km/h")
                        stat("Rain · hour",value.rain.map { "\(fmt($0)) mm" } ?? "—",sky)
                    }
                    Text("Hourly forecast from \(value.time.formatted(date:.omitted,time:.shortened)) · wind converted to km/h").font(.caption).foregroundStyle(.secondary)
                }
                if !weather.status.isEmpty { Text(weather.status).font(.caption) }
                HStack {
                    Link("MET Norway",destination:URL(string:"https://www.met.no/en")!)
                    Link("CC BY 4.0",destination:URL(string:"https://creativecommons.org/licenses/by/4.0/")!)
                    Spacer()
                    Button("Refresh") { revision += 1 }
                }.font(.caption.bold())
            } else {
                Text("Optional. Sends the area centre rounded to 0.01° to MET Norway.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .task(id:"\(pin.id)-\(pin.location)-\(enabled)-\(revision)-\(phase == .active)") {
            guard phase == .active else { return }
            repeat {
                await weather.load(pin.location,enabled:enabled)
                if !enabled { break }
                do { try await Task.sleep(for:.seconds(900)) } catch { break }
            } while !Task.isCancelled
        }
    }
}
