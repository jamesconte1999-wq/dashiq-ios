import SwiftUI
import Charts

extension Dashboard {
    var home: some View {
        page("DashIQ",incoming:capture.readings.first?.id) {
            if #available(iOS 27.0, *) {
                layoutPicker
                if layout != .shift { liveDashboard }
            }
            if layout == .shift {
                TimelineView(.periodic(from:.now,by:15)) { context in summary(context.date) }
                if #available(iOS 27.0, *) { liveDashboard }
            }
            smartControl
            if book.start == nil {
                Action("Start shift","play.fill",primary:false) { begin() }
            } else {
                Button("End shift") { confirmEnd = true }.frame(maxWidth:.infinity,minHeight:42)
            }
            ForEach(pending) { o in
                Tile {
                    eyebrow("\(o.service.rawValue) · \(o.drops) drop(s)")
                    Text("\(money(o.pay))  ·  \(fmt(o.km)) km  ·  \(fmt(o.minutes)) min").font(.headline)
                    if let name = o.venue, !name.isEmpty { Label(name,systemImage:"storefront").font(.subheadline.bold()) }
                    Text("Pause the other driver app while delivering. Resume it after drop-off.").font(.caption)
                    Action("Complete delivery","checkmark.circle.fill") { editing = o }
                }
            }
            if planner.heading { ridePanel }
            TimelineView(.periodic(from:.now,by:30)) { context in
                ShiftMap(book:$book,area:$area,speed:bikeSpeed,
                         extra:extraDistance,now:context.date,occupied:!pending.isEmpty,
                         livePoint:locator.recentPoint,homePoint:planner.home,headingHome:planner.heading)
            }
            if !planner.heading { ridePanel }
            if layout != .shift {
                TimelineView(.periodic(from:.now,by:15)) { context in summary(context.date) }
            }
            if legacyReturn { dasherButton }
            TimelineView(.periodic(from:.now,by:60)) { context in rental(context.date) }
            Tile {
                let total = priorDeliveries + done.filter { $0.service == .doorDash }.reduce(0) { $0 + $1.drops }
                HStack { eyebrow("Delivery milestones"); Spacer(); Image(systemName:"flag.checkered").foregroundStyle(lime) }
                Text("Fast Pay count · \(total) / 25").font(.headline)
                ProgressView(value:Double(min(total,25)),total:25)
                Text("Personal counter only. Confirm eligibility in Dasher.").font(.caption).foregroundStyle(.secondary)
                if promo > 0 {
                    let n = done.filter { $0.service == .doorDash && $0.earned.timeIntervalSince1970 >= promoStart }.reduce(0) { $0 + $1.drops }
                    Text("Promo tracker · \(n) / \(promo)").font(.headline)
                    ProgressView(value:Double(min(n,promo)),total:Double(promo))
                    Text("DoorDash drops since reset. Check qualifying orders in Dasher.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("Use only when safely stopped. Open Analyse for a practice offer or manual entry.").font(.footnote).foregroundStyle(.secondary)
        }
    }
    var ridePanel:some View {
        TimelineView(.periodic(from:.now,by:60)) { _ in
            RideHomePanel(planner:planner,origin:rideOrigin,originLabel:locator.recentPoint == nil ? "From "+area : "Recent GPS",speed:bikeSpeed,extra:extraDistance)
        }
    }
    func summary(_ now:Date) -> some View {
        let day = Calendar.current.startOfDay(for:now)
        let today = done.filter { $0.earned >= day }
        let gross = today.reduce(0) { $0 + $1.pay }
        let net = today.reduce(0) { $0 + $1.net } - book.costs(day,now)
        let ratio = min(1,max(0,gross / max(1,dailyGoal)))
        let shift = done.filter { $0.earned >= (book.start ?? Date.distantFuture) }
        let shiftNet = shift.reduce(0) { $0 + $1.net } - book.costs(book.start ?? now,now)
        let seconds = max(0,now.timeIntervalSince(book.start ?? now))
        let pace = seconds > 0 ? shiftNet * 3600 / seconds : 0
        return Tile(color:palette(0x14201C,0xFFFFFF)) {
            HStack {
                Circle().fill(book.start == nil ? Color.gray : lime).frame(width:8,height:8)
                eyebrow(book.start == nil ? "Off shift" : "Live · \(clock(seconds))")
                Spacer()
                Label(area,systemImage:"bicycle").font(.caption.bold()).lineLimit(1)
            }
            HStack {
                VStack(alignment:.leading,spacing:3) {
                    Text("Today’s gross").foregroundStyle(.secondary)
                    Text(money(gross)).font(.system(size:46,weight:.bold,design:.rounded)).tracking(-1.6).lineLimit(1).minimumScaleFactor(0.45)
                    Text("of \(money(dailyGoal))").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.09),lineWidth:9)
                    Circle().trim(from:0,to:CGFloat(ratio)).stroke(lime,style:StrokeStyle(lineWidth:9,lineCap:.round)).rotationEffect(.degrees(-90))
                    Text("\(Int(ratio*100))%").font(.title3.bold().monospacedDigit()).foregroundStyle(lime)
                }.frame(width:81,height:81).padding(5)
            }
            Divider()
            HStack {
                stat("Today net",money(net),lime)
                stat("Shift net / hr", seconds >= 60 ? money(pace) : "—")
                stat("Drops today","\(today.reduce(0){ $0 + $1.drops })")
            }
            if book.start != nil {
                let hourly = seconds >= 900 ? shift.reduce(0) { $0 + $1.pay } * 3600 / seconds : 0
                Text("Shift net \(money(shiftNet)) · \(shift.count) completed offers").font(.subheadline.bold())
                if gross >= dailyGoal { Text("Daily goal reached").foregroundStyle(lime) }
                else if hourly > 0 {
                    Text("At this pace · \(clock((dailyGoal-gross)*3600/hourly)) to goal · \(money(gross + hourly)) gross in 1 hr").font(.caption).foregroundStyle(sky)
                } else { Text("Pace appears after 15 min and a completion.").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
    func rental(_ now:Date) -> some View {
        Tile {
            HStack { Label("Lime pass",systemImage:"bicycle").font(.headline); Spacer()
                Button(book.passes.contains(where:{ $0.active(now) }) ? "Update" : "Set up") { passSheet = true }
            }
            if let pass = book.passes.first(where:{ $0.active(now) }) {
                let rides = pass.rides(done)
                let count = rides.reduce(0) { $0 + $1.drops }
                let left = max(0,pass.price - rides.reduce(0) { $0 + $1.net })
                HStack {
                    stat("Time left",clock(pass.end.timeIntervalSince(now)))
                    stat("Ride min","\(max(0,pass.allowance-pass.used))",lime)
                    stat("Cost / drop",count > 0 ? money(pass.price/Double(count)) : "—")
                }
                ProgressView(value:Double(max(0,pass.allowance-pass.used)),total:Double(max(1,pass.allowance)))
                Text(left > 0 ? "\(money(left)) to recover your pass cost" : "Pass cost recovered").font(.subheadline.bold())
                Text("Update used minutes from Lime. Pass cost counts once on its start date.").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("No active pass. Enter your pass when you unlock your first ride to track time and break-even.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
    var insights: some View {
        page("Insights") {
            Picker("Period",selection:$range) {
                Text("Today").tag(0); Text("7 days").tag(1); Text("30 days").tag(2)
            }.pickerStyle(.segmented)
            TimelineView(.periodic(from:.now,by:60)) { context in stats(context.date) }
            eyebrow("History · all offers")
            if book.offers.isEmpty { Text("Logged offers will appear here.").foregroundStyle(.secondary) }
            ForEach(Array(book.offers.reversed())) { o in
                Tile {
                    HStack {
                        Text(money(o.pay)).font(.title3.bold())
                        Text(o.service.rawValue).font(.caption)
                        Spacer()
                        Text(o.completed ? "Completed" : (o.accepted ? "Pending" : "Declined")).foregroundStyle(o.completed ? lime : sky)
                    }
                    if let name = o.venue, !name.isEmpty { Label(name,systemImage:"storefront").font(.subheadline.bold()) }
                    Text("\(o.drops) drop(s) · \(o.orderCount.map { String($0) } ?? "?") order(s) · \(o.pickupCount.map { String($0) } ?? "?") pickup(s)").font(.caption)
                    if let origin = o.area {
                        Text("Offer · \(origin)").font(.caption)
                        if let accepted = o.acceptedArea { Text("Accepted · \(accepted)").font(.caption) }
                        if let delivered = o.deliveredArea { Text("Completed · \(delivered)").font(.caption) }
                    }
                    if let offered = o.offeredPay, offered != o.pay { Text("Initially offered \(money(offered))").font(.caption).foregroundStyle(sky) }
                    Text("\(o.date.formatted(date:.abbreviated,time:.shortened)) · \(fmt(o.km)) km · \(fmt(o.duration)) min").font(.subheadline)
                    HStack {
                        if o.accepted { Button(o.completed ? "Edit" : "Complete") { editing = o } }
                        Spacer()
                        Button("Delete",role:.destructive) { deleting = o }.tint(.red)
                    }
                }
            }
        }
    }
    func stats(_ now:Date) -> some View {
        let cal = Calendar.current
        let start = cal.date(byAdding:.day,value:-[0,6,29][range],to:cal.startOfDay(for:now)) ?? now
        let period = DateInterval(start:start,end:now)
        let items = done.filter { $0.earned >= start }
        let gross = items.reduce(0) { $0 + $1.pay }
        let fees = book.costs(start,now)
        let net = items.reduce(0) { $0 + $1.net } - fees
        let current = Session(start:book.start ?? now,end:now)
        let time = book.sessions.reduce(current.seconds(in:period)) { $0 + $1.seconds(in:period) }
        let hours = Dictionary(grouping:items) { cal.component(.hour,from:$0.date) }
        let measured = items.filter { $0.actual != nil }
        let delta = measured.reduce(0) { $0 + $1.duration - $1.minutes } / Double(max(1,measured.count))
        return VStack(spacing:15) {
            Tile {
                eyebrow("Earnings · AUD")
                HStack { stat("Gross",money(gross)); stat("Costs",money(gross-net)); stat("Est. net",money(net),lime) }
                HStack { stat("Online",clock(time)); stat("Net / online hr",time >= 60 ? money(net*3600/time) : "—"); stat("Set aside",money(max(0,net)*reserve/100)) }
                if items.contains(where:{ $0.cost == nil }) { Text("Older records exclude travel costs and prior shift hours.").font(.caption) }
                Text("Net includes pass purchases in this period. Set-aside uses your reserve percentage.").font(.caption).foregroundStyle(.secondary)
            }
            if items.isEmpty {
                Tile { Label("Your first shift",systemImage:"chart.xyaxis.line").font(.headline)
                    Text("Complete a delivery to see hourly earnings. Add restaurant names and wait times to learn which pickups work best.").foregroundStyle(.secondary)
                }
            } else {
                Tile {
                    eyebrow("Gross by offer hour")
                    Chart(hours.keys.sorted(),id:\.self) { h in
                        BarMark(x:.value("Hour",h),y:.value("Gross",hours[h,default:[]].reduce(0) { $0 + $1.pay }))
                            .cornerRadius(4).foregroundStyle(lime.gradient)
                    }.chartXScale(domain: -1...24).chartXAxis { AxisMarks(values:[0,6,12,18,23]) }.frame(height:142)
                    if !measured.isEmpty {
                        Text("Actual time averaged \(fmt(abs(delta))) min \(delta > 0 ? "over" : "under") estimate across \(measured.count) offers.").font(.subheadline)
                    }
                }
                ranking("Platforms",items:items,key:{ $0.service.rawValue })
                ranking("Restaurants",items:items,key:{ $0.venue ?? "" })
                ranking("Areas",items:items,key:{ $0.area ?? "" })
                ranking("Weekdays",items:items,key:{ $0.date.formatted(.dateTime.weekday(.wide)) })
            }
        }
    }
    func ranking(_ title:String,items:[Offer],key:(Offer)->String) -> some View {
        let groups = Dictionary(grouping:items,by:key).filter { !$0.key.isEmpty }
        func pace(_ list:[Offer]) -> Double { list.reduce(0) { $0 + $1.net } * 60 / max(1,list.reduce(0) { $0 + $1.duration }) }
        let names = groups.keys.sorted { pace(groups[$0] ?? []) > pace(groups[$1] ?? []) }
        return Tile {
            eyebrow(title)
            if names.isEmpty { Text("Add a name when completing an offer.").font(.subheadline) }
            ForEach(Array(names.prefix(5)),id:\.self) { name in
                let list = groups[name] ?? []
                let waits = list.compactMap(\.wait)
                HStack {
                    VStack(alignment:.leading) {
                        Text(name).font(.headline)
                        Text("\(list.count) offers" + (waits.isEmpty ? "" : " · \(fmt(waits.reduce(0,+)/Double(waits.count))) min avg wait")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(); Text("\(money(pace(list)))/h").font(.subheadline.bold()).foregroundStyle(lime)
                }
            }
            Text("Trip pace before fixed costs, excluding idle time. Uses estimates when actual time is missing.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
