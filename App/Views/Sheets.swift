import DashCore
import MapKit
import SwiftUI

struct SheetScaffold<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    var title: String
    @ViewBuilder var content: Content
    var body: some View {
        NavigationStack {
            ScrollView { VStack(alignment: .leading, spacing: 14) { content }.padding(16) }
                .background(Ink.base).navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct ModeSheet: View {
    @Environment(AppModel.self) private var model
    @State private var pickHome = false
    var body: some View {
        @Bindable var model = model
        SheetScaffold(title: "How should I judge offers?") {
            ForEach(Mode.allCases) { mode in
                Button {
                    if mode == .home, model.home == nil { pickHome = true }
                    if mode == .local, model.preferences.base == nil { model.preferences.base = model.me; model.preferences.baseName = model.placeName }
                    model.preferences.mode = mode
                    Haptics.tap()
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: mode.symbol).font(.title3).frame(width: 30)
                        VStack(alignment: .leading, spacing: 2) { Text(mode.rawValue).font(.headline); Text(mode.summary).font(.subheadline).foregroundStyle(Ink.soft).multilineTextAlignment(.leading) }
                        Spacer()
                        if model.preferences.mode == mode { Image(systemName: "checkmark.circle.fill").font(.title3) }
                    }
                    .foregroundStyle(model.preferences.mode == mode ? Ink.lime : Ink.text).padding(16).frame(maxWidth: .infinity, minHeight: 72)
                    .background(Ink.card, in: .rect(cornerRadius: 20)).overlay { if model.preferences.mode == mode { RoundedRectangle(cornerRadius: 20).stroke(Ink.lime, lineWidth: 2) } }
                }.buttonStyle(Press())
            }
            Panel("Finish time", "clock.fill") {
                Toggle("I want to be done by a set time", isOn: Binding(get: { model.preferences.finishBy != nil }, set: { model.preferences.finishBy = $0 ? Date().addingTimeInterval(2 * 3600) : nil }))
                if let finish = model.preferences.finishBy {
                    DatePicker(model.preferences.mode == .home ? "Home by" : "Finish by", selection: Binding(get: { finish }, set: { model.preferences.finishBy = $0 }), in: Date()..., displayedComponents: [.hourAndMinute, .date])
                    Text(model.preferences.mode == .home ? "Offers that get you home late are marked Skip." : "Advice to move stops when too little time is left for it to pay off.").font(.footnote).foregroundStyle(Ink.soft)
                }
            }.tint(Ink.lime)
        }
        .sheet(isPresented: $pickHome) { PinPicker(title: "Home pin", start: model.home ?? model.me ?? .chatswood, note: "A nearby corner is fine. This stays on your phone, encrypted and out of backups.") { model.setHome($0) } }
    }
}

struct LayerSheet: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        SheetScaffold(title: "Map layers") {
            ForEach(MapLayer.allCases) { layer in
                Button { model.layer = layer } label: {
                    HStack(spacing: 14) {
                        Image(systemName: layer.symbol).font(.title3).frame(width: 30)
                        VStack(alignment: .leading, spacing: 2) { Text(layer.rawValue).font(.headline); Text(layer.caption).font(.subheadline).foregroundStyle(Ink.soft).multilineTextAlignment(.leading) }
                        Spacer(); if model.layer == layer { Image(systemName: "checkmark.circle.fill").font(.title3) }
                    }.foregroundStyle(model.layer == layer ? Ink.lime : Ink.text).padding(16).frame(maxWidth: .infinity, minHeight: 72).background(Ink.card, in: .rect(cornerRadius: 20))
                }.buttonStyle(Press())
            }
            if !model.signals.isEmpty {
                Panel("Shown in your driver app", "antenna.radiowaves.left.and.right") {
                    ForEach(model.signals, id: \.place.name) { s in
                        HStack { Text(s.place.name).font(.headline); Spacer(); Text(s.level.rawValue + (s.extra.map { " · +\(Format.money($0))" } ?? "")); Text(s.at, style: .relative).foregroundStyle(Ink.soft) }.font(.subheadline)
                    }
                }
            }
            Text("Dashed squares are a typical pattern based on restaurant density and meal times. Solid squares come from your own shifts. Neither is live platform data.").font(.footnote).foregroundStyle(Ink.soft)
            Text("Streets and restaurants © OpenStreetMap contributors. Terrain © Geoscience Australia, CC BY 4.0.").font(.footnote).foregroundStyle(Ink.soft)
        }.presentationDetents([.medium, .large])
    }
}

struct WeatherSheet: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        SheetScaffold(title: "Riding weather") {
            if !model.preferences.weather { Panel { Text("Weather is turned off in Setup.").foregroundStyle(Ink.soft) } }
            else if let sky = SkyUse.usable(model.weather.sky, enabled: true, now: Date()) {
                let place = model.gazetteer.suburb(at: sky.point)?.name ?? "Sydney"
                Panel {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(place), Sydney").font(.headline).foregroundStyle(Ink.soft)
                            Text("\(Int(sky.temperature.rounded()))°").font(.figure(64)).foregroundStyle(Ink.text)
                            if let feels = sky.feelsLike { Text("Feels like \(Int(feels.rounded()))°").font(.subheadline).foregroundStyle(Ink.soft) }
                        }
                        Spacer()
                        Image(systemName: sky.symbol).symbolRenderingMode(.multicolor).font(.system(size: 60))
                    }
                    HStack {
                        Metric("humidity", sky.humidity.map { "\(Int($0))%" } ?? "–")
                        Metric("rain · hour", sky.rain.map { String(format: "%.1f mm", $0) } ?? "–")
                        Metric("wind" + (sky.windFrom.map { " from \(Point.compassName($0))" } ?? ""), "\(Int(sky.wind)) km/h")
                        Metric("gusts", sky.gust.map { "\(Int($0)) km/h" } ?? "–")
                    }
                }
                let notices = sky.notices(Date())
                if !notices.isEmpty {
                    Panel("Worth knowing", "exclamationmark.triangle.fill") { ForEach(notices) { n in Label { Text(n.text).foregroundStyle(Ink.text) } icon: { Image(systemName: n.symbol).foregroundStyle(n.serious ? Ink.red : Ink.amber) } } }
                }
                Panel("Next hours", "clock.fill") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 18) {
                            ForEach(sky.hours.filter { $0.time > Date().addingTimeInterval(-3600) }) { h in
                                VStack(spacing: 7) {
                                    Text(h.time, format: .dateTime.hour()).font(.caption).foregroundStyle(Ink.soft)
                                    Image(systemName: h.rain >= 0.2 ? "cloud.rain.fill" : "sun.max.fill").symbolRenderingMode(.multicolor).frame(height: 24)
                                    Text("\(Int(h.temperature.rounded()))°").font(.figure(18, .bold))
                                    Text(h.rainChance.map { "\($0)%" } ?? String(format: "%.1f mm", h.rain)).font(.caption.weight(.semibold)).foregroundStyle(h.rain >= 0.2 ? Ink.sky : Ink.soft)
                                    Text("\(Int(h.wind))").font(.caption).foregroundStyle(Ink.soft)
                                }
                            }
                        }
                    }
                    Text("Temperature, chance of rain, wind in km/h").font(.caption).foregroundStyle(Ink.soft)
                }
                if sky.slowdown > 1 { Text("Ride times are stretched by \(Int((sky.slowdown - 1) * 100))% for these conditions.").font(.footnote).foregroundStyle(Ink.soft) }
                HStack {
                    Text("Forecast for \(place) from \(sky.source.rawValue), \(sky.fetched.formatted(date: .omitted, time: .shortened)).").font(.footnote).foregroundStyle(Ink.soft)
                    Spacer()
                    Link("Source", destination: URL(string: sky.source == .openMeteo ? "https://open-meteo.com" : "https://api.met.no")!).font(.footnote)
                }
            } else {
                Panel {
                    if model.me == nil && model.preferences.base == nil {
                        Label("Turn on location or set a home area to get the forecast.", systemImage: "location.slash")
                    } else if model.weather.failed || model.weather.sky != nil {
                        Label("No forecast right now. Check your connection.", systemImage: "wifi.slash")
                    } else {
                        HStack { ProgressView(); Text("Getting the forecast") }
                    }
                }
            }
            if model.preferences.weather { BigButton("Refresh", "arrow.clockwise", .quiet) { Task { if let here = model.me ?? model.preferences.base { await model.weather.refresh(here, force: true) } } } }
        }
    }
}

struct PinPicker: View {
    @Environment(\.dismiss) private var dismiss
    var title: String, start: Point, note: String, save: (Point) -> Void
    @State private var camera: MapCameraPosition
    @State private var centre: Point
    init(title: String, start: Point, note: String, save: @escaping (Point) -> Void) {
        self.title = title; self.start = start; self.note = note; self.save = save
        _centre = State(initialValue: start)
        _camera = State(initialValue: .region(MKCoordinateRegion(center: start.coordinate, latitudinalMeters: 900, longitudinalMeters: 900)))
    }
    var body: some View {
        NavigationStack {
            Map(position: $camera, interactionModes: [.pan, .zoom]) {}
                .onMapCameraChange(frequency: .continuous) { centre = Point($0.region.center) }
                .overlay { Image(systemName: "mappin").font(.system(size: 40, weight: .bold)).foregroundStyle(Ink.lime).shadow(radius: 4).offset(y: -20).allowsHitTesting(false) }
                .ignoresSafeArea(edges: .bottom)
                .safeAreaInset(edge: .bottom) {
                    VStack(spacing: 12) { Text(note).font(.subheadline).foregroundStyle(Ink.soft); BigButton("Use this spot", "checkmark") { save(centre); dismiss() } }.padding(16).background(Ink.card)
                }
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
