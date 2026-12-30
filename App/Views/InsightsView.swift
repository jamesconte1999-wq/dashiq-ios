import Charts
import DashCore
import SwiftUI

struct InsightsView: View {
    @Environment(AppModel.self) private var model
    @State private var range = Range.week
    enum Range: String, CaseIterable { case today = "Today", week = "7 days", month = "28 days" }

    private var period: DateInterval {
        let today = model.today, back = [Range.today: 0, .week: 6, .month: 27][range]!
        return DateInterval(start: Demand.sydney.date(byAdding: .day, value: -back, to: today.start)!, end: today.end)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Picker("Period", selection: $range) { ForEach(Range.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                    let s = Summary(model.journal, period: period, now: Date()), done = model.journal.completed.filter { period.contains($0.earnedAt) }
                    headline(s)
                    if done.isEmpty { Panel("Nothing delivered yet", "bicycle") { Text("Finish a delivery and this page starts showing what earns well for you.").foregroundStyle(Ink.soft) } }
                    if range != .today, !done.isEmpty { days(done) }
                    ForEach(Insights.findings(model.journal, now: Date())) { f in
                        Panel(f.title, f.symbol) { Text(f.detail).font(.subheadline).foregroundStyle(Ink.soft) }
                    }
                    floor
                    if !done.isEmpty {
                        ranking("Restaurants", "storefront.fill", Insights.groups(done) { $0.merchants })
                        ranking("Where offers arrive", "mappin.and.ellipse", Insights.groups(done) { [$0.area ?? ""] })
                        ranking("Apps", "square.stack.fill", Insights.groups(done) { [$0.platform.rawValue] })
                        hours(done)
                    }
                    milestones
                }.padding(16)
            }.background(Ink.base).navigationTitle("Insights")
        }
    }

    private func headline(_ s: Summary) -> some View {
        Panel {
            HStack(alignment: .firstTextBaseline) {
                Text(Format.money(s.net)).font(.figure(46)).foregroundStyle(Ink.text).lineLimit(1).minimumScaleFactor(0.6)
                Text("net").font(.headline).foregroundStyle(Ink.soft)
                Spacer()
                if range == .today { Gauge(value: min(1, s.gross / max(1, model.preferences.dailyGoal))) { } currentValueLabel: { Text("\(Int(s.gross / max(1, model.preferences.dailyGoal) * 100))%").font(.figure(15, .bold)) }.gaugeStyle(.accessoryCircularCapacity).tint(Ink.lime).accessibilityLabel("Daily goal") }
            }
            HStack { Metric("per hour online", s.perHour.map(Format.dollars) ?? "–", tint: Ink.lime); Metric("per trip hour", s.perTripHour.map(Format.dollars) ?? "–"); Metric("online", Format.clock(s.online)) }
            HStack { Metric("gross", Format.money(s.gross)); Metric("costs", Format.money(s.variable + s.fixed)); Metric("waiting", s.idleShare.map { "\(Int($0 * 100))%" } ?? "–") }
            HStack { Metric("drops", "\(s.drops)"); Metric("distance", Format.km(s.km)); Metric("accepted", s.acceptance.map { "\(Int($0 * 100))%" } ?? "–") }
            if model.preferences.reservePercent > 0 { Text("Set aside \(Format.money(max(0, s.net) * model.preferences.reservePercent / 100)) at \(Int(model.preferences.reservePercent))%.").font(.footnote).foregroundStyle(Ink.soft) }
        }
    }
    private func days(_ done: [Offer]) -> some View {
        let rows = Dictionary(grouping: done) { Demand.sydney.startOfDay(for: $0.earnedAt) }.map { ($0.key, $0.value.reduce(0) { $0 + $1.pay }) }.sorted { $0.0 < $1.0 }
        return Panel("Gross by day", "chart.bar.fill") {
            Chart(rows, id: \.0) { BarMark(x: .value("Day", $0.0, unit: .day), y: .value("Gross", $0.1)).foregroundStyle(Ink.lime).cornerRadius(5) }
                .chartXAxis { AxisMarks(values: .stride(by: .day, count: range == .week ? 1 : 7)) { AxisValueLabel(format: range == .week ? .dateTime.weekday(.abbreviated) : .dateTime.day().month()) } }
                .chartYAxis { AxisMarks { v in AxisGridLine().foregroundStyle(Ink.line); AxisValueLabel { if let d = v.as(Double.self) { Text("$\(Int(d))") } } } }.frame(height: 170)
        }
    }
    private func hours(_ done: [Offer]) -> some View {
        let rows = Insights.groups(done) { ["\(Demand.sydney.component(.hour, from: $0.date))"] }.compactMap { g in Int(g.name).map { ($0, g.hourly) } }.sorted { $0.0 < $1.0 }
        return Panel("Net per trip hour, by time of day", "clock.fill") {
            Chart(rows, id: \.0) { BarMark(x: .value("Hour", $0.0), y: .value("Net", $0.1), width: 12).foregroundStyle(Ink.sky).cornerRadius(4) }
                .chartXScale(domain: 6...24).chartXAxis { AxisMarks(values: [6, 9, 12, 15, 18, 21, 24]) { v in AxisValueLabel { if let h = v.as(Int.self) { Text(h == 12 ? "12p" : h < 12 ? "\(h)a" : h == 24 ? "12a" : "\(h - 12)p") } } } }
                .chartYAxis { AxisMarks { v in AxisGridLine().foregroundStyle(Ink.line); AxisValueLabel { if let d = v.as(Double.self) { Text("$\(Int(d))") } } } }.frame(height: 150)
        }
    }
    @ViewBuilder private func ranking(_ title: String, _ symbol: String, _ rows: [Insights.Group]) -> some View {
        if !rows.isEmpty {
            Panel(title, symbol) {
                ForEach(rows.prefix(5)) { g in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(g.name).font(.body.weight(.semibold)).foregroundStyle(Ink.text)
                            Text("\(Format.plural(g.trips, "trip"))" + (g.wait.map { " · \(Int($0.rounded())) min wait" } ?? "")).font(.footnote).foregroundStyle(Ink.soft)
                        }
                        Spacer(); Text("\(Format.dollars(g.hourly))/h").font(.figure(20, .bold)).foregroundStyle(g.trips >= 3 ? Ink.lime : Ink.soft)
                    }
                }
                Text("Net per trip hour. Grey means fewer than three trips.").font(.caption).foregroundStyle(Ink.soft)
            }
        }
    }
    @ViewBuilder private var floor: some View {
        ForEach([Platform.doorDash, .uber], id: \.self) { p in
            if let w = MinimumEarnings.week(model.journal.offers, platform: p, containing: Date()), let rate = MinimumEarnings.rate(on: Date()) {
                Panel("\(p.rawValue) minimum earnings, this week", "shield.lefthalf.filled") {
                    HStack { Metric("on deliveries", Format.clock(w.engagedHours * 3600)); Metric("paid", Format.money(w.pay)); Metric("floor", Format.money(w.floor)) }
                    Text(w.shortfall > 0 ? "About \(Format.money(w.shortfall)) under the floor so far. If the period ended now, \(p.spoken) should top that up. It is not counted in your earnings." : "You are above the floor, so no top-up applies.")
                        .font(.subheadline).foregroundStyle(w.shortfall > 0 ? Ink.amber : Ink.soft)
                    Text("\(Format.money(rate)) an hour for e-bikes, for time from accepting to completing. Tips and waiting are excluded." + (p == .uber ? " Uber may settle over a different period." : "") + (MinimumEarnings.isCurrent(Date()) ? "" : " This rate may be out of date.")).font(.footnote).foregroundStyle(Ink.soft)
                    Link("Fair Work rules", destination: MinimumEarnings.source).font(.footnote.weight(.semibold))
                }
            }
        }
    }
    private var milestones: some View {
        let door = model.journal.completed.filter { $0.platform == .doorDash }, total = model.preferences.priorDrops + door.reduce(0) { $0 + $1.drops }
        return Panel("Milestones", "flag.checkered") {
            Text("Fast Pay: \(min(total, 25)) of 25 deliveries").font(.subheadline.weight(.semibold))
            ProgressView(value: Double(min(total, 25)), total: 25).tint(Ink.lime)
            if model.preferences.promoGoal > 0 {
                let n = door.filter { $0.earnedAt >= model.preferences.promoStart ?? .distantPast }.reduce(0) { $0 + $1.drops }
                Text("Promotion: \(n) of \(model.preferences.promoGoal) drops").font(.subheadline.weight(.semibold))
                ProgressView(value: Double(min(n, model.preferences.promoGoal)), total: Double(model.preferences.promoGoal)).tint(Ink.sky)
            }
            Text("Your own count. Check eligibility in the driver app.").font(.caption).foregroundStyle(Ink.soft)
        }
    }
}
