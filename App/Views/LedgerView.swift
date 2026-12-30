import DashCore
import SwiftUI

struct LedgerView: View {
    @Environment(AppModel.self) private var model
    @State private var filter = Filter.trips
    @State private var editing: Offer?
    @State private var search = ""
    enum Filter: String, CaseIterable { case trips = "Trips", passed = "Passed", all = "All" }

    private var rows: [(Date, [Offer])] {
        let list = model.journal.offers.filter { o in
            let kind: Bool = switch filter { case .trips: o.isDone || o.isActive || o.status == .cancelled; case .passed: [.declined, .expired, .seen].contains(o.status); case .all: true }
            return kind && (search.isEmpty || (o.title + " " + (o.area ?? "") + " " + o.platform.rawValue).localizedCaseInsensitiveContains(search))
        }
        return Dictionary(grouping: list) { Demand.sydney.startOfDay(for: $0.date) }.map { ($0.key, $0.value.sorted { $0.date > $1.date }) }.sorted { $0.0 > $1.0 }
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("Show", selection: $filter) { ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(.init())
                if rows.isEmpty { ContentUnavailableView("No entries", systemImage: "list.bullet.rectangle", description: Text("Offers appear here as DashIQ reads them.")).listRowBackground(Color.clear) }
                ForEach(rows, id: \.0) { day, offers in
                    Section {
                        ForEach(offers) { o in
                            Button { editing = o } label: { LedgerRow(offer: o) }
                                .listRowBackground(Ink.card)
                                .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { model.delete(o) } }
                        }
                    } header: {
                        HStack { Text(day, format: .dateTime.weekday(.wide).day().month()); Spacer(); Text(Format.money(offers.filter(\.isDone).reduce(0) { $0 + $1.pay })).monospacedDigit() }.font(.subheadline.weight(.semibold)).foregroundStyle(Ink.soft)
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Ink.base).searchable(text: $search, prompt: "Restaurant, area or app").navigationTitle("Ledger")
            .safeAreaInset(edge: .bottom) { if let undo = model.undo { Banner(text: undo.text, symbol: "checkmark.circle.fill", action: "Undo") { model.performUndo() }.padding(12) } }
            .sheet(item: $editing) { o in OfferEditor(offer: o).presentationBackground(Ink.base) }
        }
    }
}

struct LedgerRow: View {
    var offer: Offer
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.headline).foregroundStyle(tint).frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(offer.title).font(.body.weight(.semibold)).foregroundStyle(Ink.text).lineLimit(1)
                Text("\(offer.date.formatted(date: .omitted, time: .shortened)) · \(offer.platform.rawValue) · \(Format.km(offer.km)) · \(Format.minutes(offer.engaged))").font(.footnote).foregroundStyle(Ink.soft).lineLimit(1)
                if offer.trail.contains(where: { $0.automatic && ($0.what.hasPrefix("Accepted") || $0.what.hasPrefix("Delivered")) }) { Label("Logged automatically", systemImage: "wand.and.stars").font(.caption).foregroundStyle(Ink.sky) }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(Format.money(offer.pay)).font(.figure(18, .bold)).foregroundStyle(offer.isDone ? Ink.text : Ink.soft)
                Text(word).font(.caption.weight(.semibold)).foregroundStyle(tint)
            }
        }.frame(minHeight: 52).accessibilityElement(children: .combine)
    }
    private var symbol: String { switch offer.status { case .completed: "checkmark.circle.fill"; case .accepted: "bicycle.circle.fill"; case .declined: "xmark.circle"; case .expired: "clock.badge.xmark"; case .cancelled: "slash.circle"; case .seen: "eye.circle" } }
    private var tint: Color { switch offer.status { case .completed: Ink.lime; case .accepted: Ink.sky; default: Ink.soft } }
    private var word: String { switch offer.status { case .completed: "Delivered"; case .accepted: "In progress"; case .declined: "Declined"; case .expired: "Expired"; case .cancelled: "Cancelled"; case .seen: "Not decided" } }
}

struct OfferEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var offer: Offer
    @State private var pay: String
    @State private var tip: String
    @State private var actual: String
    @State private var wait: String
    @State private var names: String
    init(offer: Offer) {
        _offer = State(initialValue: offer)
        func n(_ v: Double?) -> String { v.map { String(format: "%g", $0) } ?? "" }
        _pay = State(initialValue: String(format: "%.2f", offer.pay))
        _tip = State(initialValue: n(offer.tip))
        _actual = State(initialValue: n(offer.actualMinutes))
        _wait = State(initialValue: n(offer.waitMinutes))
        _names = State(initialValue: offer.merchants.joined(separator: " + "))
    }
    private func number(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")) }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    row("Paid, including tip", $pay); row("Tip part", $tip); row("Actual minutes", $actual); row("Restaurant wait, minutes", $wait)
                } header: { Text("Offered \(Format.money(offer.offered)) for \(Format.km(offer.km)) in \(Format.minutes(offer.minutes))") } footer: { Text("Entering the tip separately keeps the minimum-earnings figure right.") }
                Section("Trip") {
                    Picker("Status", selection: $offer.status) { Text("Delivered").tag(Offer.Status.completed); Text("In progress").tag(Offer.Status.accepted); Text("Declined").tag(Offer.Status.declined); Text("Expired").tag(Offer.Status.expired); Text("Cancelled").tag(Offer.Status.cancelled); Text("Not decided").tag(Offer.Status.seen) }
                    Picker("App", selection: $offer.platform) { ForEach(Platform.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    TextField("Restaurants", text: $names, axis: .vertical)
                    Stepper("Drops: \(offer.drops)", value: $offer.drops, in: 1...9)
                    if let a = offer.area { LabeledContent("Offered near", value: a) }
                    if let d = offer.dropArea { LabeledContent("Ended near", value: d) }
                }
                Section("What happened") {
                    ForEach(offer.trail.indices, id: \.self) { i in
                        let e = offer.trail[i]
                        VStack(alignment: .leading, spacing: 2) { Text(e.what).font(.subheadline); Text("\(e.at.formatted(date: .omitted, time: .standard)) · \(e.automatic ? "automatic" : "you")").font(.caption).foregroundStyle(Ink.soft) }
                    }
                }
                Section { Button("Delete entry", role: .destructive) { model.delete(offer); dismiss() } }
            }
            .scrollContentBackground(.hidden).background(Ink.base).navigationTitle("Edit entry").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        offer.pay = number(pay) ?? offer.pay; offer.tip = number(tip); offer.actualMinutes = number(actual); offer.waitMinutes = number(wait)
                        offer.merchants = names.components(separatedBy: " + ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        offer.dropsConfirmed = true
                        if offer.isDone, offer.finished == nil { offer.finished = offer.date.addingTimeInterval(offer.engaged * 60) }
                        model.update(offer); dismiss()
                    }.disabled(number(pay) == nil || (offer.isActive && model.trip != nil && model.trip?.id != offer.id))
                }
            }
        }
    }
    private func row(_ label: String, _ value: Binding<String>) -> some View { LabeledContent(label) { TextField("–", text: value).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit() } }
}
