import DashCore
import SwiftUI

/// The verdict, then the money, then why. Readable in one glance at arm's length.
struct OfferDeck: View {
    @Environment(AppModel.self) private var model
    var card: LiveCard
    var others: [LiveCard]
    var now: Date

    var body: some View {
        let offer = card.offer
        VStack(alignment: .leading, spacing: 14) {
            if let a = card.picture?.assessment {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: a.verdict.symbol).font(.title2.weight(.heavy)).foregroundStyle(Ink.base).frame(width: 46, height: 46).background(a.verdict.tint, in: .circle)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(offer.addOn ? "Add-on" : a.verdict.title).font(.title.bold()).foregroundStyle(a.verdict.tint)
                        Text(offer.platform.rawValue + (offer.shopping ? " · Shop & Deliver" : "")).font(.subheadline.weight(.semibold)).foregroundStyle(Ink.soft)
                    }
                    Spacer()
                    Countdown(offer: offer, gone: card.gone, now: now)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(Format.dollars(a.hourly.mid)).font(.figure(48)).foregroundStyle(Ink.text)
                            .contentTransition(.numericText())
                        Text("/hr").font(.headline).foregroundStyle(Ink.soft)
                        Spacer(minLength: 0)
                        Text(Format.money(offer.pay)).font(.figure(28)).foregroundStyle(Ink.text)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    Text("\(Format.dollars(a.hourly.low))–\(Format.dollars(a.hourly.high)) with \(model.preferences.mode == .home ? "ride home" : "ride back")").font(.caption).foregroundStyle(Ink.soft)
                }
                HStack {
                    Metric("distance", Format.km(offer.km), size: 20)
                    Metric(offer.minutes == nil ? "estimated" : "likely time", Format.minutes(a.minutes.mid), size: 20)
                    Metric(offer.dropsCertain ? (offer.drops == 1 ? "drop" : "drops") : "drops, check", "\(offer.drops)", tint: offer.dropsCertain ? Ink.text : Ink.amber, size: 20)
                }
                Text(offer.merchants.isEmpty ? "Restaurant not read" : offer.merchants.joined(separator: " + ")).font(.headline).foregroundStyle(Ink.text).lineLimit(2)
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(a.reasons.prefix(3)) { r in
                        Label { Text(r.text).foregroundStyle(Ink.text) } icon: { Image(systemName: r.symbol).foregroundStyle(r.tone.tint).frame(width: 22) }.font(.subheadline)
                    }
                    if a.method != .unknown { Text("Drop area from \(a.method.rawValue.lowercased())").font(.caption).foregroundStyle(Ink.soft) }
                }
            } else {
                HStack { ProgressView(); Text("Working out \(Format.money(offer.pay))").font(.headline).foregroundStyle(Ink.text) }
            }
            if let other = others.last, let b = other.picture?.assessment {
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(other.offer.platform.rawValue) \(Format.money(other.offer.pay))").font(.subheadline.bold()).foregroundStyle(Ink.text)
                        Text(model.comparison?.text ?? "Seen earlier").font(.subheadline).foregroundStyle(Ink.sky)
                    }
                    Spacer()
                    Text("\(Format.dollars(b.hourly.mid))/h").font(.figure(22, .bold)).foregroundStyle(b.verdict.tint)
                }
            }
            HStack(spacing: 10) {
                BigButton("I declined", "xmark", .quiet) { model.decline(card.id) }
                BigButton("I accepted", "checkmark") { model.accept(card.id) }
            }
            Text("Accept or decline in the driver app. This only keeps your log right.").font(.caption).foregroundStyle(Ink.soft)
        }
    }
}

/// Shown once the offer has left the screen. iOS gives no sign of which button was tapped, so this asks straight away.
struct OutcomeCard: View {
    @Environment(AppModel.self) private var model
    var card: LiveCard
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Did you take this offer?").font(.title2.bold()).foregroundStyle(Ink.text)
                    Text("\(Format.money(card.offer.pay)) · \(card.offer.merchants.first ?? card.offer.platform.rawValue)").font(.headline).foregroundStyle(Ink.soft).lineLimit(1)
                }
                Spacer()
                if let a = card.picture?.assessment { Text("\(Format.dollars(a.hourly.mid))/h").font(.figure(24, .bold)).foregroundStyle(a.verdict.tint) }
            }
            HStack(spacing: 10) {
                BigButton("Declined", "xmark", .quiet) { model.decline(card.id) }
                BigButton("Accepted", "checkmark") { model.accept(card.id) }
            }
            Text("DashIQ answers this itself when the driver app shows the pickup screen.").font(.caption).foregroundStyle(Ink.soft)
        }
    }
}

struct Countdown: View {
    var offer: LiveOffer, gone: Date?, now: Date
    var body: some View {
        if let end = offer.expires, end > now {
            let left = end.timeIntervalSince(now), span = max(left, end.timeIntervalSince(offer.firstSeen))
            ZStack {
                Circle().stroke(Ink.line, lineWidth: 5)
                Circle().trim(from: 0, to: left / span).stroke(left < 10 ? Ink.red : Ink.lime, style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
                Text("\(Int(left))").font(.figure(18, .bold)).foregroundStyle(Ink.text)
            }.frame(width: 48, height: 48).accessibilityLabel("\(Int(left)) seconds left")
        } else { Tag(gone == nil ? "On screen" : "Seen \(Int(now.timeIntervalSince(offer.lastSeen)))s ago") }
    }
}
