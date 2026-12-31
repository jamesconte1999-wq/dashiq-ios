import DashCore
import SwiftUI

/// The live screen. The map fills it; one card at the bottom always answers "what should I do now?".
struct CockpitView: View {
    @Environment(AppModel.self) private var model
    @State private var follow = true
    @State private var recentre = 0
    @State private var sheet: Sheet?
    enum Sheet: String, Identifiable { case mode, weather, manual, layers; var id: String { rawValue } }

    var body: some View {
        CockpitMap(follow: $follow, recentre: recentre)
            .ignoresSafeArea()
            .overlay(alignment: .top) { TopStrip(openWeather: { sheet = .weather }).padding(.horizontal, 12).padding(.top, 4) }
            .overlay(alignment: .bottom) {
                VStack(alignment: .trailing, spacing: 12) {
                    controls
                    Deck(openManual: { sheet = .manual }, openMode: { sheet = .mode })
                }.padding(.horizontal, 12).padding(.bottom, 10)
            }
            .sheet(item: $sheet) { which in
                Group {
                    switch which {
                    case .mode: ModeSheet()
                    case .weather: WeatherSheet()
                    case .manual: ManualOffer()
                    case .layers: LayerSheet()
                    }
                }.presentationBackground(Ink.base)
            }
    }

    private var controls: some View {
        VStack(spacing: 0) {
            round("square.3.layers.3d", "Map layers") { sheet = .layers }
            Divider().frame(width: 30)
            round(follow ? "location.fill" : "location", "Centre on me") { follow = true; recentre += 1 }
        }
        .background(.regularMaterial, in: .rect(cornerRadius: 18)).overlay { RoundedRectangle(cornerRadius: 18).stroke(Ink.line.opacity(0.6)) }
    }
    private func round(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(Ink.text).frame(width: 52, height: 52).contentShape(.rect) }
            .buttonStyle(Press()).accessibilityLabel(label)
    }
}

/// Time online, money and weather at a glance.
struct TopStrip: View {
    @Environment(AppModel.self) private var model
    var openWeather: () -> Void
    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { _ in
            let today = model.todaySummary, shift = model.shiftSummary
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Format.money(today.gross)).font(.figure(26)).foregroundStyle(Ink.text).contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.7)
                    HStack(spacing: 6) {
                        Circle().fill(dot).frame(width: 8, height: 8)
                        Text(status(shift)).font(.footnote.weight(.semibold)).foregroundStyle(Ink.soft).lineLimit(1)
                    }
                }.accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                if let rate = shift?.perHour {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(Format.dollars(rate)).font(.figure(26)).foregroundStyle(rate >= model.worth ? Ink.lime : Ink.amber)
                        Text("net / hour").font(.footnote.weight(.semibold)).foregroundStyle(Ink.soft)
                    }.accessibilityElement(children: .combine)
                }
                Button(action: openWeather) {
                    weatherBadge
                }.buttonStyle(Press()).accessibilityLabel("Weather")
            }
            .padding(.leading, 18).padding(.trailing, 10).padding(.vertical, 9)
            .background(.regularMaterial, in: .rect(cornerRadius: 24)).overlay { RoundedRectangle(cornerRadius: 24).stroke(Ink.line.opacity(0.6)) }
        }
    }
    private var dot: Color { !model.onShift ? Ink.soft : model.isPaused ? Ink.amber : model.capture.isLive ? Ink.lime : Ink.red }
    private var weatherBadge: some View {
        let sky = SkyUse.usable(model.weather.sky, enabled: model.preferences.weather, now: Date())
        return VStack(spacing: 2) {
            Image(systemName: sky?.symbol ?? "cloud").symbolRenderingMode(.multicolor).font(.title3)
            Text(sky.map { "\(Int($0.temperature.rounded()))°" } ?? "–").font(.figure(15, .bold)).foregroundStyle(Ink.text)
        }.frame(width: 48, height: 48)
        .overlay(alignment: .topTrailing) { if !(sky?.notices(Date()).isEmpty ?? true) { Circle().fill(Ink.amber).frame(width: 9, height: 9) } }
    }
    private func status(_ s: Summary?) -> String {
        guard model.onShift, let s else { return "Off shift" }
        if model.isPaused { return "On a break" }
        return Format.clock(s.online) + (model.capture.isLive ? " · reading" : " · not reading")
    }
}

/// One card, chosen by what matters most right now.
struct Deck: View {
    @Environment(AppModel.self) private var model
    var openManual: () -> Void, openMode: () -> Void
    var body: some View {
        VStack(spacing: 10) {
            if let problem = model.saveProblem {
                Banner(text: "Not saved: \(problem)", symbol: "externaldrive.badge.exclamationmark", action: "Retry") { model.retrySave() }.foregroundStyle(Ink.red)
            }
            if let notice = model.notice { Banner(text: notice, symbol: "info.circle.fill", action: "Dismiss") { model.notice = nil } }
            if let undo = model.undo { Banner(text: undo.text, symbol: "checkmark.circle.fill", action: "Undo") { model.performUndo() } }
            else if let recent = declinedJustNow {
                Banner(text: "\(Format.money(recent.offer.pay)) logged as declined", symbol: "xmark.circle.fill", action: "I accepted it") { model.accept(recent.id) }
            }
            card
        }
        .animation(.snappy(duration: 0.28), value: model.visibleCards).animation(.snappy(duration: 0.28), value: model.lifecycle.stage)
        .animation(.snappy(duration: 0.28), value: model.question).animation(.snappy(duration: 0.28), value: model.onShift)
    }
    /// An offer the driver app showed as declined a moment ago, in case that reading was wrong.
    private var declinedJustNow: LiveCard? {
        guard model.trip == nil, model.question == nil, model.lifecycle.pendingOffer == nil else { return nil }
        return model.cards.last { c in
            guard let gone = c.gone, Date().timeIntervalSince(gone) < 600 else { return false }
            return model.journal.offers.first { $0.id == c.id }?.status == .declined
        }
    }
    @ViewBuilder private var card: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let cards = model.visibleCards
            Group {
                if model.question == .completed || model.trip != nil { TripCard() }
                else if let top = cards.last, top.gone == nil { OfferDeck(card: top, others: Array(cards.dropLast()), now: context.date) }
                else if model.question == .accepted, let offer = model.pendingOffer { AskCard(offer: offer) }
                else if let top = cards.last { OutcomeCard(card: top) }
                else if model.isPaused { BreakCard() }
                else if model.onShift { WaitingCard(now: context.date, openManual: openManual, openMode: openMode) }
                else { ReadyCard(openMode: openMode, openManual: openManual) }
            }
            .padding(18)
            .background(Ink.card, in: .rect(cornerRadius: 30)).overlay { RoundedRectangle(cornerRadius: 30).stroke(Ink.line.opacity(0.7)) }
            .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
        }
    }
}

struct Banner: View {
    var text: String, symbol: String, action: String, run: () -> Void
    var body: some View {
        HStack {
            Label(text, systemImage: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Ink.text)
            Spacer(minLength: 8)
            Button(action, action: run).font(.subheadline.bold()).foregroundStyle(Ink.lime).frame(minHeight: 44)
        }.padding(.horizontal, 16).padding(.vertical, 2).background(Ink.raised, in: .rect(cornerRadius: 18)).transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

struct ReadyCard: View {
    @Environment(AppModel.self) private var model
    var openMode: () -> Void, openManual: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.advice?.kind == .move ? model.advice!.headline : "Ready near \(model.placeName)").font(.title2.bold()).foregroundStyle(Ink.text)
                    Text(model.here.map { "About \(String(format: "%.1f", $0.mean)) offers an hour here now. \($0.evidence == .pattern ? "Typical pattern until you have history." : $0.evidence.rawValue + ".")" } ?? "Turn on location to see what to expect here.")
                        .font(.subheadline).foregroundStyle(Ink.soft)
                }
                Spacer()
                ModeButton(action: openMode)
            }
            BigButton("Start shift", "play.fill") { model.startShift() }
            Button(action: openManual) { Label("Check an offer by hand", systemImage: "photo.on.rectangle.angled").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44) }.foregroundStyle(Ink.sky)
        }
    }
}

struct ModeButton: View {
    @Environment(AppModel.self) private var model
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) { Image(systemName: model.preferences.mode.symbol).font(.title3); Text(model.preferences.mode.rawValue).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7) }
                .foregroundStyle(Ink.lime).frame(width: 78, height: 54).background(Ink.lime.opacity(0.13), in: .rect(cornerRadius: 16))
        }.buttonStyle(Press()).accessibilityLabel("Mode, \(model.preferences.mode.rawValue)")
    }
}

struct WaitingCard: View {
    @Environment(AppModel.self) private var model
    var now: Date
    var openManual: () -> Void, openMode: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !model.capture.isLive { CaptureWarning() }
            if let ride = model.ride { RidePanel(ride: ride) } else {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.advice?.headline ?? "Waiting for offers").font(.title2.bold()).foregroundStyle(model.advice?.kind == .move ? Ink.lime : Ink.text)
                        Text(model.advice?.detail ?? "Turn on location for advice on where to wait.").font(.subheadline).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    ModeButton(action: openMode)
                }
                HStack {
                    Metric("waiting", model.waitingSince.map { Format.clock(now.timeIntervalSince($0)) } ?? "–")
                    Metric("offer in 10 min", model.here.map { "\(Int($0.chance(within: 10) * 100))%" } ?? "–")
                    Metric("worth waiting for", "\(Format.dollars(model.worth))/h", tint: Ink.lime)
                }
                if let advice = model.advice, advice.kind == .move, let place = advice.place {
                    HStack(spacing: 8) { Tag(advice.evidence.rawValue, "chart.bar.fill", tint: Ink.sky); Tag("\(Int(advice.certainty * 100))% sure", "dial.medium.fill", tint: Ink.sky) }
                    BigButton("Cycle to \(place.name)", "arrow.triangle.turn.up.right.diamond.fill") { model.startRide(to: place.point, name: place.name) }
                }
            }
            HStack(spacing: 10) {
                driver(.doorDash, "Dasher"); driver(.uber, "Uber")
                Menu {
                    Button("Take a break", systemImage: "pause.fill") { model.togglePause() }
                    Button("Check an offer by hand", systemImage: "photo.on.rectangle.angled", action: openManual)
                    Button("End shift", systemImage: "stop.fill", role: .destructive) { model.endShift() }
                } label: { Image(systemName: "ellipsis").font(.headline).foregroundStyle(Ink.text).frame(width: 56, height: 52).background(Ink.raised, in: .rect(cornerRadius: 16)) }
                .accessibilityLabel("More")
            }
        }
    }
    private func driver(_ p: Platform, _ name: String) -> some View {
        Button { model.openDriver(p) } label: {
            Label(name, systemImage: "arrow.up.forward.app.fill").font(.headline).foregroundStyle(Ink.text).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 52).background(Ink.raised, in: .rect(cornerRadius: 16))
        }.buttonStyle(Press())
    }
}

struct CaptureWarning: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button { model.capture.start() } label: {
            HStack {
                Image(systemName: "viewfinder").font(.title3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.capture.status == .asking ? "Waiting for iOS approval" : "Offers are not being read").font(.subheadline.bold())
                    Text(reason).font(.caption).multilineTextAlignment(.leading)
                }
                Spacer()
                Text("Turn on").font(.subheadline.bold())
            }.foregroundStyle(Ink.amber).padding(12).frame(maxWidth: .infinity).background(Ink.amber.opacity(0.13), in: .rect(cornerRadius: 16))
        }.buttonStyle(Press())
    }
    private var reason: String { if case .stopped(let why) = model.capture.status { why } else { "Choose your whole screen when iOS asks" } }
}

struct BreakCard: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("On a break").font(.title2.bold()).foregroundStyle(Ink.text)
            Text("Waiting time, location and screen reading are paused.").font(.subheadline).foregroundStyle(Ink.soft)
            BigButton("Resume shift", "play.fill") { model.togglePause() }
            BigButton("End shift", "stop.fill", .quiet) { model.endShift() }
        }
    }
}

struct AskCard: View {
    @Environment(AppModel.self) private var model
    var offer: Offer
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Did you accept this?").font(.title2.bold()).foregroundStyle(Ink.text)
            Text("\(Format.money(offer.offered)) · \(offer.title)").font(.headline).foregroundStyle(Ink.soft)
            HStack(spacing: 10) {
                BigButton("No", "xmark", .quiet) { model.decline(offer.id) }
                BigButton("Yes", "checkmark") { model.accept(offer.id) }
            }
        }
    }
}

struct TripCard: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let trip = model.trip {
            let stage = model.lifecycle.stage
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text(heading(stage)).font(.title2.bold()).foregroundStyle(Ink.text)
                    Spacer()
                    Text(Format.money(trip.offered)).font(.figure(26)).foregroundStyle(Ink.lime)
                }
                if let ride = model.ride { RidePanel(ride: ride) } else { StageTrack(stage: stage) }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(trip.title).font(.headline).foregroundStyle(Ink.text).lineLimit(2)
                        Text("\(Format.plural(trip.drops, "drop")) · \(Format.km(trip.km)) · \(Format.minutes(trip.minutes)) planned").font(.subheadline).foregroundStyle(Ink.soft)
                    }
                    Spacer()
                    if let start = trip.milestones.accepted { Text(start, style: .timer).font(.figure(20, .bold)).foregroundStyle(Ink.text).multilineTextAlignment(.trailing).frame(width: 84, alignment: .trailing) }
                }
                if let extra = model.addOn {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) { Text("Add-on \(Format.money(extra.offer.pay))").font(.headline).foregroundStyle(Ink.text); Text("\(Format.km(extra.offer.km)) more. Did you accept it?").font(.subheadline).foregroundStyle(Ink.soft) }
                        Spacer()
                        Button("Include") { model.include(extra) }.font(.headline).foregroundStyle(Ink.onLime).padding(.horizontal, 18).frame(minHeight: 48).background(Ink.lime, in: .capsule)
                    }.padding(12).background(Ink.raised, in: .rect(cornerRadius: 18))
                }
                if model.question == .completed { Text("It looks like you have finished. Is it delivered?").font(.subheadline.weight(.semibold)).foregroundStyle(Ink.amber) }
                next(stage)
                HStack(spacing: 10) {
                    if model.ride == nil, let to = stage == .toPickup ? trip.pickup : trip.dropoff, stage != .atPickup {
                        BigButton(stage == .toPickup ? "Directions" : "Drop area", "arrow.triangle.turn.up.right.diamond.fill", .quiet) { model.startRide(to: to, name: stage == .toPickup ? trip.title : "Estimated drop area") }
                    }
                    Menu {
                        ForEach([Stage.toPickup, .atPickup, .toDropoff], id: \.self) { s in Button(heading(s)) { model.reached(s) } }
                        Button("Delivered", systemImage: "checkmark") { model.complete() }
                        Button("Cancel this trip", systemImage: "xmark", role: .destructive) { model.cancelTrip() }
                    } label: { Label("Fix", systemImage: "slider.horizontal.3").font(.headline).foregroundStyle(Ink.text).frame(maxWidth: .infinity, minHeight: 56).background(Ink.raised, in: .rect(cornerRadius: 18)) }
                }
            }
        }
    }
    @ViewBuilder private func next(_ stage: Stage) -> some View {
        if model.question == .completed || stage == .toDropoff || stage == .atDropoff { BigButton("Delivered", "checkmark") { model.complete() } }
        else if stage == .atPickup { BigButton("Order collected", "bag.fill") { model.reached(.toDropoff) } }
        else { BigButton("At the restaurant", "storefront.fill") { model.reached(.atPickup) } }
    }
    private func heading(_ s: Stage) -> String {
        switch s { case .toPickup: "Ride to pickup"; case .atPickup: "At the restaurant"; case .toDropoff: "Ride to customer"; case .atDropoff: "At the customer"; default: "Delivering" }
    }
}

struct StageTrack: View {
    var stage: Stage
    private let steps: [(Stage, String)] = [(.toPickup, "bicycle"), (.atPickup, "bag.fill"), (.toDropoff, "bicycle"), (.atDropoff, "house.fill")]
    var body: some View {
        let at = steps.firstIndex { $0.0 == stage } ?? 0
        HStack(spacing: 6) {
            ForEach(steps.indices, id: \.self) { i in
                VStack(spacing: 6) {
                    Image(systemName: steps[i].1).font(.footnote.bold()).foregroundStyle(i <= at ? Ink.lime : Ink.soft)
                    Capsule().fill(i <= at ? Ink.lime : Ink.line).frame(height: 5)
                }
            }
        }.accessibilityElement().accessibilityLabel("Step \(at + 1) of 4")
    }
}

private struct RidePanel: View {
    @Environment(AppModel.self) private var model
    let ride: AppModel.Ride
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Label(ride.name, systemImage: "bicycle").font(.subheadline.bold()).foregroundStyle(Ink.soft).lineLimit(1)
                Text(ride.stale ? "Waiting for accurate GPS" : ride.status)
                    .font(.headline).foregroundStyle(Ink.lime)
                if ride.ready, let p = ride.progress, let route = ride.route {
                    let fraction = min(1, p.remaining / max(1, route.leg.metres))
                    let minutes = route.leg.minutes(speed: model.preferences.speed) * fraction
                    HStack(spacing: 5) {
                        Text(Format.km(p.remaining / 1000))
                        Text("· ETA")
                        Text(Date().addingTimeInterval(minutes * 60), style: .time)
                        Text("· \(Int(route.leg.climb.rounded())) m total climb")
                    }.font(.caption.weight(.semibold)).foregroundStyle(Ink.text).lineLimit(1).minimumScaleFactor(0.75)
                }
            }
            Spacer(minLength: 0)
            Button { model.stopRide() } label: {
                Image(systemName: "xmark").font(.headline).foregroundStyle(Ink.text)
                    .frame(width: 44, height: 44).background(Ink.raised, in: .circle)
            }.accessibilityLabel("Stop cycling guidance")
        }
    }
}
