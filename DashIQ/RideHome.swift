import SwiftUI
import MapKit

final class ReturnPlanner:ObservableObject {
    @Published private(set) var home:Point?
    @Published var heading = false
    @Published var message = ""
    private let file = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("ride-base.json")

    init() {
        if let data = try? Data(contentsOf:file) { home = try? JSONDecoder().decode(Point.self,from:data) }
    }
    func set(_ point:Point?) {
        do {
            if let point {
                try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
                try JSONEncoder().encode(point).write(to:file,options:[.atomic,.completeFileProtection])
                var url = file
                var flags = URLResourceValues()
                flags.isExcludedFromBackup = true
                try url.setResourceValues(flags)
            } else if FileManager.default.fileExists(atPath:file.path) {
                try FileManager.default.removeItem(at:file)
            }
            home = point; message = ""; heading = point != nil
        } catch { message = "Couldn’t update the saved pin. Unlock your phone and retry." }
    }
}

struct PrivatePin:View {
    let title:String
    let save:(Point)->Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var fix = OneFix()
    @State private var camera:MapCameraPosition
    @State private var center:Point
    @State private var confirmed = false
    init(title:String,initial:Point,save:@escaping(Point)->Void) {
        self.title = title; self.save = save
        _center = State(initialValue:initial)
        _camera = State(initialValue:initial.camera)
    }
    var body:some View {
        NavigationStack {
            VStack(spacing:16) {
                Text("Pan and zoom to centre the crosshair on a nearby intersection. No street address is needed.").font(.subheadline)
                Map(position:$camera,interactionModes:[.pan,.zoom]) {}
                    .onMapCameraChange(frequency:.onEnd) { context in center = .from(context.region.center) }
                    .overlay { Image(systemName:"plus.circle.fill").font(.largeTitle).foregroundStyle(.white,.black).allowsHitTesting(false) }
                    .clipShape(RoundedRectangle(cornerRadius:20))
                Button("Centre on my location") { fix.locate() }
                if !fix.message.isEmpty { Text(fix.message).font(.caption) }
                Toggle("The crosshair is in the right place",isOn:$confirmed)
                Action("Use this pin","mappin.circle.fill") { save(center); dismiss() }.disabled(!confirmed)
            }.padding().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } } }
            .onChange(of:fix.point) { _,value in
                if let value {
                    confirmed = false
                    center = value
                    camera = .region(MKCoordinateRegion(center:value.coordinate,latitudinalMeters:450,longitudinalMeters:450))
                }
            }
        }
    }
}

struct RideHomePanel:View {
    @ObservedObject var planner:ReturnPlanner
    let origin:Point?
    let originLabel:String
    let speed:Double
    let extra:Double
    @State private var edit = false
    @State private var route:Double?
    @State private var loading = false
    @State private var failure = false
    @State private var revision = 0

    var body:some View {
        Tile {
            HStack {
                Label("Ride home",systemImage:"house.fill").font(.headline)
                Spacer()
                Menu {
                    Button("Set home pin") { edit = true }
                    if planner.home != nil {
                        Button("Forget home",role:.destructive) { planner.set(nil) }
                    }
                } label: { Image(systemName:"ellipsis.circle").frame(width:36,height:36) }
            }
            if !planner.message.isEmpty { Text(planner.message).font(.caption) }
            if let home = planner.home {
                Toggle("Finishing soon · heading home",isOn:$planner.heading)
                if let origin {
                    let km = route ?? origin.km(to:home)*(1+extra)
                    let mins = Int(ceil(km*60/max(1,speed)))
                    HStack {
                        stat("Ride back","\(fmt(km)) km",lime)
                        stat("E-bike","~\(mins) min")
                        stat("Home by",Date().addingTimeInterval(Double(mins)*60).formatted(date:.omitted,time:.shortened))
                    }
                    Text("\(originLabel) · \(route == nil ? "Direct distance plus travel allowance" : "Apple cycling distance") at \(fmt(speed)) km/h.").font(.caption)
                    if failure { Text("Cycling route unavailable. Showing a rough estimate.").font(.caption).foregroundStyle(cautionTone) }
                    Button(loading ? "Checking…" : "Check bicycle route") { revision += 1 }.disabled(loading)
                    Text("Route checks send the two points to Apple Maps.").font(.caption).foregroundStyle(.secondary)
                } else { Text("Choose a waiting area or enable shift location to estimate the ride back.").font(.caption) }
                Action("Cycle home","bicycle") {
                    let item = MKMapItem(placemark:MKPlacemark(coordinate:home.coordinate))
                    item.name = "Home"
                    item.openInMaps(launchOptions:[MKLaunchOptionsDirectionsModeKey:MKLaunchOptionsDirectionsModeCycling])
                }
            } else {
                Text("Save a private pin to estimate your ride back and compare final deliveries.").font(.subheadline)
                Button("Set home pin") { edit = true }
            }
        }
        .sheet(isPresented:$edit) {
            PrivatePin(title:"Home pin",initial:planner.home ?? origin ?? .chatswood) { planner.set($0) }
        }
        .onChange(of:origin) { _,_ in route = nil; failure = false }
        .onChange(of:planner.home) { _,_ in route = nil; failure = false }
        .task(id:revision) {
            guard revision > 0,let start = origin,let end = planner.home else { return }
            loading = true; failure = false; route = nil
            defer { loading = false }
            let request = MKDirections.Request()
            request.source = MKMapItem(placemark:MKPlacemark(coordinate:start.coordinate))
            request.destination = MKMapItem(placemark:MKPlacemark(coordinate:end.coordinate))
            request.transportType = .cycling
            do {
                let response = try await MKDirections(request:request).calculate()
                guard !Task.isCancelled,planner.home == end else { return }
                if let path = response.routes.first(where:{ $0.transportType.contains(.cycling) }) { route = path.distance/1000 }
                else { failure = true }
            } catch { if !Task.isCancelled { failure = true } }
        }
    }
}

extension Dashboard {
    var savedAreas:[AreaPin] { (book.mapPins ?? AreaPin.initial).filter { $0.merchant == nil } }
    var rideOrigin:Point? { locator.recentPoint ?? savedAreas.first(where:{ AreaPin.key($0.area) == AreaPin.key(area) })?.location }
    func returnEstimate(_ quote:Quote, destination:Point?) -> ReturnEstimate? {
        guard let home = planner.home,let origin = rideOrigin,let destination else { return nil }
        return ReturnEstimate(home:home,start:origin,finish:destination,trip:quote.offer,speed:bikeSpeed,extra:extraDistance,cost:costBike)
    }
    func returnRange(_ quote:Quote) -> ReturnRange? {
        guard let home = planner.home,let origin = rideOrigin else { return nil }
        return ReturnRange(home:home,start:origin,trip:quote.offer,speed:bikeSpeed,extra:extraDistance,cost:costBike)
    }
    func autoDrop(_ reading:LiveReading) -> Point? {
        guard let name = reading.offer.destination else { return nil }
        return savedAreas.first { $0.area == name }?.location
    }
    @ViewBuilder func homeImpact(_ quote:Quote,destination:Point?,compact:Bool = false) -> some View {
        if planner.heading {
            if let v = returnEstimate(quote,destination:destination) {
                VStack(alignment:.leading,spacing:5) {
                    Label(abs(v.gain) < 0.25 ? "Similar distance home" : "~\(fmt(abs(v.gain))) km \(v.gain > 0 ? "closer to home" : "farther from home")",systemImage:"house.fill")
                        .foregroundStyle(v.gain >= -0.25 ? lime : cautionTone).font(.subheadline.bold())
                    Text("~\(v.minutes) min back · \(money(v.hourly))/h incl. return").font(.caption.bold())
                    if !compact {
                        Text("~\(max(0,v.extraTime)) min extra vs going straight home. Rough e-bike estimate from pins, before pass and tax.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                if let range = returnRange(quote) {
                    VStack(alignment:.leading,spacing:5) {
                        Label("Final drop unknown · direction unverified",systemImage:"location.slash").font(.caption).foregroundStyle(sky)
                        Text("~\(range.lowMinutes)–\(range.highMinutes) min back · \(money(range.lowHourly))–\(money(range.highHourly))/h incl. return").font(.caption.bold())
                        if !compact {
                            Text("Rough scenarios from offer distance, not actual cycling routes. No location entry needed; review only if you want a narrower estimate.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Label("No return estimate · waiting area or location needed",systemImage:"house").font(.caption).foregroundStyle(sky)
                }
            }
        }
    }
    @ViewBuilder var destinationEditor:some View {
        if planner.home != nil {
            Toggle("Finishing soon · heading home",isOn:$planner.heading)
            if planner.heading {
                Menu {
                    ForEach(savedAreas) { pin in Button(pin.area) { chosenDrop = pin.location; dropName = pin.area } }
                    Button("Choose on map") { placingDrop = true }
                    Button("Clear",role:.destructive) { chosenDrop = nil; dropName = "" }
                } label: { Label(dropName.isEmpty ? "Refine final drop (optional)" : "Final drop · "+dropName,systemImage:"mappin.circle.fill") }
                .sheet(isPresented:$placingDrop) {
                    PrivatePin(title:"Final drop area",initial:chosenDrop ?? rideOrigin ?? .chatswood) {
                        chosenDrop = $0; dropName = "Temporary pin"
                    }
                }
                if let q = quote { homeImpact(q,destination:chosenDrop) }
            }
        }
    }
}
