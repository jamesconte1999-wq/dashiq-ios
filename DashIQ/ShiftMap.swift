import SwiftUI
import MapKit

enum HeatLayer:String,CaseIterable {
    case offers = "Demand", earnings = "Net/trip h", pickups = "Pickups"
}

struct ShiftMap:View {
    @Binding var book:Ledger
    @Binding var area:String
    let speed:Double
    let extra:Double
    let now:Date
    let occupied:Bool
    let livePoint:Point?
    let homePoint:Point?
    let headingHome:Bool
    @State private var expanded = false
    @State private var layer = HeatLayer.offers
    @State private var camera = Point.chatswood.camera
    @State private var center = Point.chatswood
    @State private var selection:UUID?
    @State private var adding = false
    @State private var deleting:AreaPin?
    @State private var hourOffset = 0
    @State private var dayOffset = 0
    @State private var initial = true
    @StateObject private var location = OneFix()

    var pins:[AreaPin] { book.mapPins ?? AreaPin.initial }
    var zones:[AreaPin] { pins.filter { $0.merchant == nil } }
    var current:AreaPin? { zones.first { AreaPin.key($0.area) == AreaPin.key(area) } }
    var selected:AreaPin? { pins.first { $0.id == selection } ?? current }
    var idle:IdleClock { book.idle ?? IdleClock() }
    var date:Date {
        let next = Calendar.current.date(byAdding:.day,value:dayOffset,to:now) ?? now
        return Calendar.current.date(bySettingHour:hourOffset < 0 ? Calendar.current.component(.hour,from:next) : hourOffset,minute:0,second:0,of:next) ?? next
    }
    var body:some View {
        let history = idle.history(now)
        let data = zones.reduce(into:[String:LocalDemand]()) { records,pin in
            records[AreaPin.key(pin.area)] = LocalDemand(name:pin.area,offers:book.offers,scans:book.scans ?? [],spans:history,now:now)
        }
        return Tile {
            HStack {
                Label("Smart map",systemImage:"map.fill").font(.headline)
                Spacer()
                Menu {
                    ForEach(zones) { pin in
                        Button(pin.area) { activate(pin) }
                    }
                    Button("Add waiting area") { layer = .offers; adding = true }
                } label: {
                    Label(area.isEmpty ? "Choose area" : area,systemImage:"chevron.down").font(.subheadline.bold()).lineLimit(1)
                }
            }
            Picker("Layer",selection:$layer) {
                ForEach(HeatLayer.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            if layer == .offers { timeControls }
            heatMap(data)
            HStack {
                Button { if let p = livePoint { move(p) } else { location.locate() } } label: { Label("Locate",systemImage:"location.fill") }
                Spacer()
                Button { expanded.toggle() } label: { Image(systemName:expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") }.accessibilityLabel(expanded ? "Collapse map" : "Expand map")
                Spacer()
                Button { adding = true } label: { Label(layer == .pickups ? "Pin pickup" : "Pin area",systemImage:"plus.circle.fill") }
            }.frame(minHeight:36).font(.subheadline.bold())
            if !location.message.isEmpty { Text(location.message).font(.caption).foregroundStyle(.secondary) }
            if layer == .pickups {
                Text("Pin confirmed restaurants at the crosshair. Markers show your recorded trips.").font(.caption)
            } else {
                Text(layer == .offers ? "Personal offers per waiting hour · selected time slot · grey = learning. Not live platform demand." : "Net per completed trip hour · last 12 weeks · grey = fewer than 3 trips. Before fixed fees; excludes idle time.").font(.caption).foregroundStyle(.secondary)
            }
            if current == nil { Text("Pin your current area to include it in the map.").font(.footnote).foregroundStyle(cautionTone) }
            if layer == .offers { zoneRank(data) }
            idlePanel(data)
            if let pin = selected,let model = data[AreaPin.key(pin.area)] {
                Divider()
                details(pin,model)
            }
            if let pin = current {
                Divider()
                AreaWeather(pin:pin)
            }
        }
        .onAppear {
            if initial { initial = false; hourOffset = -1; if let pin = current { move(pin.location) } }
        }
        .onChange(of:location.point) { _,p in if let p { move(p) } }
        .onChange(of:area) { _,_ in if let pin = current { selection = pin.id; move(pin.location) } }
        .onChange(of:layer) { _,_ in selection = current?.id }
        .sheet(isPresented:$adding) {
            PinEditor(point:center,area:area,merchant:layer == .pickups,offers:book.offers) { pin in save(pin) }
        }
        .alert("Remove this pin?",isPresented:Binding(get:{deleting != nil},set:{if !$0 { deleting = nil }})) {
            Button("Remove",role:.destructive) {
                guard let item = deleting else { return }
                book.mapPins = pins.filter { $0.id != item.id && !(item.merchant == nil && AreaPin.key(item.area) == AreaPin.key($0.area)) }
                book.save(); selection = nil
            }
            Button("Cancel",role:.cancel) {}
        } message: { Text("Removing an area also removes its pickup pins. Your logged trips and waiting periods stay on this phone.") }
    }

    func move(_ point:Point) { center = point; camera = point.camera }
    func activate(_ pin:AreaPin) {
        area = pin.area; selection = pin.id; move(pin.location)
    }
    func save(_ pin:AreaPin) {
        var values = pins
        if pin.merchant != nil && current == nil {
            values.append(AreaPin(area:pin.area,location:pin.location))
        }
        values.removeAll {
            AreaPin.key($0.area) == AreaPin.key(pin.area) && AreaPin.key($0.merchant ?? "") == AreaPin.key(pin.merchant ?? "")
        }
        values.append(pin)
        book.mapPins = values; book.save()
        if pin.merchant == nil { activate(pin) } else { selection = pin.id; move(pin.location) }
    }
    func metric(_ pin:AreaPin,_ data:[String:LocalDemand]) -> Double? {
        guard let model = data[AreaPin.key(pin.area)] else { return nil }
        if layer == .offers { return model.prediction(date).rate }
        guard model.stats.completed.count >= 3 else { return nil }
        return model.stats.hourly
    }
    func magnitude(_ pin:AreaPin,_ data:[String:LocalDemand]) -> Double { max(0,metric(pin,data) ?? 0) }

    var timeControls: some View {
        HStack {
            eyebrow("Demand window")
            Spacer()
            Menu {
                ForEach(0..<7,id:\.self) { d in
                    let option = Calendar.current.date(byAdding:.day,value:d,to:now) ?? now
                    Button(option.formatted(.dateTime.weekday(.wide))) { dayOffset = d }
                }
            } label: { Text(date.formatted(.dateTime.weekday(.abbreviated))) }
            Menu {
                Button("Current time") { dayOffset = 0; hourOffset = -1 }
                ForEach(0..<12,id:\.self) { h in Button("\(h*2)–\(h*2+2)h") { hourOffset = h*2 } }
            } label: { Text("\(LocalDemand.slot(date,.current).hour):00–\(LocalDemand.slot(date,.current).hour+2):00") }
        }.font(.subheadline.bold())
    }

    @ViewBuilder func zoneRank(_ data:[String:LocalDemand]) -> some View {
        let origin = livePoint ?? current?.location
        let ranked = zones.filter { metric($0,data) != nil }.sorted { magnitude($0,data) > magnitude($1,data) }
        if ranked.isEmpty {
            Label("Learning your local demand",systemImage:"chart.line.uptrend.xyaxis").font(.subheadline.bold())
            Text("Keep Smart location enabled and log shifts. Each time slot needs at least 30 waiting minutes across two dates. No invented hotspots.").font(.caption).foregroundStyle(.secondary)
        } else {
            Text("Best observed demand · selected window").font(.subheadline.bold())
            ForEach(Array(ranked.prefix(3))) { pin in
                if let slot = data[AreaPin.key(pin.area)]?.prediction(date),let rate = slot.rate {
                    Button { selection = pin.id; move(pin.location) } label: {
                        HStack {
                            VStack(alignment:.leading,spacing:3) {
                                Text(pin.area).font(.subheadline.bold())
                                Text("\(slot.observations) offers · \(Int(slot.minutes)) waiting min · \(slot.days.count) dates").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment:.trailing,spacing:3) {
                                Text("\(fmt(rate))/h").font(.subheadline.bold()).foregroundStyle(lime)
                                if let origin {
                                    Text("~\(Int(ceil(origin.km(to:pin.location)*(1+max(0,extra))*60/max(1,speed)))) min ride").font(.caption).foregroundStyle(.secondary)
                                }
                                if headingHome, let homePoint {
                                    Text("~\(Int(ceil(pin.location.km(to:homePoint)*(1+max(0,extra))*60/max(1,speed)))) min home").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }.frame(minHeight:44)
                    }.buttonStyle(.plain)
                }
            }
            Text("Ride times use direct distance with your cycling allowance, not measured routes.").font(.caption).foregroundStyle(.secondary)
        }
    }
    func heatMap(_ data:[String:LocalDemand]) -> some View {
        let top = max(1,zones.map { magnitude($0,data) }.max() ?? 0)
        let colour = layer == .offers ? Color.teal : Color.orange
        return Map(position:$camera,interactionModes:[.pan,.zoom]) {
            if layer != .pickups {
                ForEach(zones) { pin in
                    let strength = magnitude(pin,data)/top
                    if strength > 0 {
                        MapCircle(center:pin.location.coordinate,radius:480).foregroundStyle(colour.opacity(0.10+0.23*strength))
                        MapCircle(center:pin.location.coordinate,radius:245).foregroundStyle(colour.opacity(0.13+0.43*strength))
                    }
                    Annotation(pin.area,coordinate:pin.location.coordinate) {
                        Button { selection = pin.id } label: {
                            Text(metric(pin,data).map { layer == .offers ? "\(fmt($0))/h" : money($0)+"/h" } ?? "Learning")
                                .font(.caption.bold().monospacedDigit()).foregroundStyle(Color.white)
                                .padding(8).background(pin.id == selected?.id ? Color.indigo : metric(pin,data) == nil ? Color.gray : Color.black,in:Capsule())
                        }.buttonStyle(.plain).accessibilityLabel(pin.area)
                    }
                }
            } else {
                ForEach(pins.filter { $0.merchant != nil }) { pin in
                    Annotation(pin.merchant ?? "",coordinate:pin.location.coordinate) {
                        Button { selection = pin.id } label: {
                            Image(systemName:"storefront.fill").foregroundStyle(.white).padding(9)
                                .background(pin.id == selection ? Color.indigo : Color.teal,in:Circle())
                        }.buttonStyle(.plain).accessibilityLabel(pin.merchant ?? "Pickup")
                    }
                }
            }
            if let homePoint, headingHome {
                Annotation("Home",coordinate:homePoint.coordinate) {
                    Image(systemName:"house.fill").foregroundStyle(.white).padding(9).background(Color.indigo,in:Circle())
                }
            }
            if let here = livePoint ?? location.point {
                Annotation(livePoint == nil ? "Last fix" : "Recent GPS",coordinate:here.coordinate) {
                    Circle().fill(.blue).frame(width:15,height:15).overlay(Circle().stroke(.white,lineWidth:2))
                }
            }
        }
        .mapStyle(.standard(elevation:.flat,pointsOfInterest:.excludingAll))
        .onMapCameraChange(frequency:.onEnd) { context in center = .from(context.region.center) }
        .overlay { Image(systemName:"plus").foregroundStyle(.primary).padding(4).background(.thinMaterial,in:Circle()).allowsHitTesting(false) }
        .frame(height:expanded ? 440 : 320).clipShape(RoundedRectangle(cornerRadius:18))
    }

    @ViewBuilder func idlePanel(_ data:[String:LocalDemand]) -> some View {
        if let start = book.start {
            let minutes = idle.since.map { max(0,now.timeIntervalSince($0)/60) } ?? 0
            HStack {
                stat(occupied ? "On trip" : idle.paused ? "Paused" : "Waiting","\(Int(minutes)) min",lime)
                stat("Shift idle","\(Int(idle.minutes(from:start,to:now))) min")
                if !occupied {
                    Button(idle.paused ? "Resume" : "Pause idle") {
                        var clock = idle
                        clock.paused.toggle()
                        clock.sync(now:Date(),area:area,working:true,occupied:false)
                        book.idle = clock; book.save()
                    }.font(.footnote.bold()).frame(minHeight:44)
                }
            }
            if let origin = current, !occupied && !idle.paused {
                if let tip = PositionTip.choose(origin:origin,pins:zones,demand:data,at:now,idle:minutes,speed:speed,extra:extra,occupied:false) {
                    Button { selection = tip.pin.id; move(tip.pin.location) } label: {
                        Label("Consider \(tip.pin.area) · ~\(tip.minutes) min away",systemImage:"arrow.up.right.circle.fill")
                    }.font(.subheadline.bold())
                    Text("About \(fmt(tip.expected)) recorded offers per 30 min after travel, based on past waits. Distance is estimated from area centres. Switch area on arrival.").font(.caption)
                } else if minutes >= 10 {
                    Text("No clear advantage to moving yet. Comparing nearby areas with enough wait history.").font(.caption)
                }
            }
        }
    }

    @ViewBuilder func details(_ pin:AreaPin,_ model:LocalDemand) -> some View {
        let stats = pin.merchant.map { name in
            AreaStats(offers:model.stats.offers.filter { row in
                (row.venue ?? "").components(separatedBy:" · ").contains { AreaPin.key($0) == AreaPin.key(name) }
            })
        } ?? model.stats
        HStack {
            Text(pin.merchant ?? pin.area).font(.headline)
            Spacer()
            if pin.merchant == nil && pin.id != current?.id {
                Button("Wait here") { activate(pin) }.font(.footnote.bold())
            }
            Menu {
                Button("Cycle here") {
                    let item = MKMapItem(placemark:MKPlacemark(coordinate:pin.location.coordinate))
                    item.name = pin.merchant ?? pin.area
                    item.openInMaps(launchOptions:[MKLaunchOptionsDirectionsModeKey:MKLaunchOptionsDirectionsModeCycling])
                }
                Button("Remove pin",role:.destructive) { deleting = pin }
            } label: { Image(systemName:"ellipsis.circle").frame(width:36,height:36) }
        }
        HStack {
            stat("Trip net",money(stats.net))
            stat("Net / trip hr",stats.hourly.map(money) ?? "—",lime)
            stat("Avg wait",stats.meanWait.map { "\(fmt($0)) min" } ?? "—")
        }
        Text("\(stats.completed.count) trips · \(stats.waits.count) waits · before fixed fees. Includes estimated times if actuals are missing.").font(.caption).foregroundStyle(.secondary)
        if pin.merchant != nil {
            Text("For stacked trips, pay and wait cover the entire trip.").font(.caption)
        } else {
            prediction(model)
        }
        ForEach([Platform.doorDash,Platform.uber],id:\.self) { platform in
            let p = stats.platform(platform)
            HStack {
                Text(platform.rawValue).bold()
                Spacer()
                Text("\(p.offerCount) offers · \(money(p.net)) · \(p.hourly.map(money) ?? "—")/h")
            }.font(.caption).monospacedDigit()
        }
    }

    @ViewBuilder func prediction(_ model:LocalDemand) -> some View {
        let slot = model.prediction(date)
        eyebrow("Personal demand · \(slot.hour)–\(slot.hour+2)h")
        if layer != .offers { timeControls }
        if let pace = slot.rate {
            Text("~\(fmt(pace)) recorded offers per waiting hour").font(.headline).foregroundStyle(lime)
        } else {
            Text("Learning · needs 30 minutes across two dates in this time slot.").font(.subheadline)
        }
        Text("\(slot.observations) offers during \(Int(slot.minutes)) idle min · \(slot.days.count) dates. Personal history only.").font(.caption).foregroundStyle(.secondary)
    }
}

struct PinEditor:View {
    let area:String
    let merchant:Bool
    let offers:[Offer]
    let save:(AreaPin)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var point:Point
    @State private var camera:MapCameraPosition
    @State private var name = ""
    @State private var results:[MKMapItem] = []
    @State private var message = ""
    @State private var searching = false
    init(point:Point,area:String,merchant:Bool,offers:[Offer],save:@escaping(AreaPin)->Void) {
        self.area = area; self.merchant = merchant; self.offers = offers; self.save = save
        _point = State(initialValue:point)
        _camera = State(initialValue:point.camera)
    }
    var names:[String] {
        let rows = offers.filter { !merchant || AreaPin.key($0.area ?? "") == AreaPin.key(area) }
        let list = rows.flatMap { merchant ? ($0.venue ?? "").components(separatedBy:" · ") : [$0.area ?? ""] }
        return Set(list.filter { !$0.isEmpty }).sorted()
    }
    var clean:String { name.trimmingCharacters(in:.whitespacesAndNewlines) }
    var body:some View {
        NavigationStack {
            Form {
                Section(merchant ? "Restaurant in \(area)" : "Waiting area") {
                    TextField(merchant ? "Pickup name" : "Area name",text:$name)
                    if !names.isEmpty {
                        Menu("Choose from history") {
                            ForEach(names,id:\.self) { item in Button(item) { name = item } }
                        }
                    }
                    Button(searching ? "Searching…" : "Find in Apple Maps") { Task { await search() } }
                        .disabled(searching || clean.isEmpty)
                    if !message.isEmpty { Text(message).font(.caption) }
                    ForEach(results.indices,id:\.self) { index in
                        let item = results[index]
                        Button {
                            point = .from(item.placemark.coordinate)
                            camera = point.camera
                            results = []
                            message = "Check the centre before saving."
                        } label: {
                            VStack(alignment:.leading) {
                                Text(item.name ?? "Place")
                                Text(item.placemark.title ?? "").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section {
                    Map(position:$camera,interactionModes:[.pan,.zoom]) {}
                        .onMapCameraChange(frequency:.onEnd) { point = .from($0.region.center) }
                        .overlay { Image(systemName:"plus.circle.fill").font(.title).foregroundStyle(.white,.black).allowsHitTesting(false) }
                        .frame(height:215)
                    Text("Pan to put the crosshair on the right place. Saving the same name moves its pin. Search sends the name and map region to Apple.").font(.caption)
                    if !merchant { Text("Saving selects this area for new offers and waiting time.").font(.caption) }
                }
            }
            .navigationTitle(merchant ? "Pin pickup" : "Pin area").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("Save") {
                        save(AreaPin(area:merchant ? area : clean,location:point,merchant:merchant ? clean : nil))
                        dismiss()
                    }.disabled(clean.isEmpty || searching || (merchant && AreaPin.key(area).isEmpty))
                }
            }
        }
    }
    @MainActor func search() async {
        searching = true; defer { searching = false }
        message = ""; results = []
        let query = MKLocalSearch.Request()
        query.naturalLanguageQuery = merchant ? clean+" "+area : clean
        query.region = MKCoordinateRegion(center:point.coordinate,latitudinalMeters:10000,longitudinalMeters:10000)
        do {
            let response = try await MKLocalSearch(request:query).start()
            results = Array(response.mapItems.prefix(4))
            message = results.isEmpty ? "No match. Pan to place the pin." : "Choose a match to move the crosshair."
        } catch { message = "Search unavailable. Pan to place the pin." }
    }
}
