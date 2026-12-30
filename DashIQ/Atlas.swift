import Foundation

struct Point: Codable, Equatable {
    var lat: Double
    var lon: Double
    static let chatswood = Point(lat:-33.797,lon:151.181)
    func km(to point:Point) -> Double {
        let rad = Double.pi / 180
        let a = pow(sin((point.lat-lat)*rad/2),2) + cos(lat*rad)*cos(point.lat*rad)*pow(sin((point.lon-lon)*rad/2),2)
        return 12742 * asin(sqrt(min(1,max(0,a))))
    }
    var coarse: Point { Point(lat:(lat*100).rounded()/100,lon:(lon*100).rounded()/100) }
}

struct AreaPin: Codable, Identifiable {
    var id = UUID()
    let area: String
    var location: Point
    var merchant: String?
    static let initial = [AreaPin(area:"Chatswood",location:.chatswood)]
    static func key(_ name:String) -> String {
        name.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
    }
}

struct IdleSpan: Codable {
    let area:String
    let start:Date
    var end:Date
}

struct IdleClock: Codable {
    var spans:[IdleSpan] = []
    var since:Date?
    var area = ""
    var paused = false
    mutating func sync(now:Date, area name:String, working:Bool, occupied:Bool) {
        if !working { paused = false }
        let on = working && !occupied && !paused
        let key = AreaPin.key(name)
        if let start = since, !on || key != area {
            if now > start { spans.append(IdleSpan(area:area,start:start,end:now)) }
            since = nil
        }
        if on && since == nil { since = now; area = key }
    }
    func history(_ now:Date) -> [IdleSpan] {
        guard let start = since, now > start else { return spans }
        return spans + [IdleSpan(area:area,start:start,end:now)]
    }
    func minutes(from date:Date, to now:Date) -> Double {
        history(now).reduce(0) { $0 + max(0,$1.end.timeIntervalSince(max($1.start,date)))/60 }
    }
}

struct AreaStats {
    let offers:[Offer]
    var scans:[ScanEvent] = []
    var offerCount:Int { offers.count + scans.count }
    var completed:[Offer] { offers.filter(\.completed) }
    var net:Double { completed.reduce(0) { $0 + $1.net } }
    var hourly:Double? {
        let minutes = completed.reduce(0) { $0 + $1.duration }
        return minutes > 0 ? net*60/minutes : nil
    }
    var waits:[Double] { completed.compactMap(\.wait) }
    var meanWait:Double? { waits.isEmpty ? nil : waits.reduce(0,+)/Double(waits.count) }
    func platform(_ p:Platform) -> AreaStats { AreaStats(offers:offers.filter { $0.service == p },scans:scans.filter { $0.platform == p }) }
}

struct ForecastSlot: Identifiable {
    var id:String { "\(weekday)-\(hour)" }
    let weekday:Int
    let hour:Int
    var observations = 0
    var minutes = 0.0
    var days = Set<Date>()
    var rate:Double? {
        guard days.count >= 2, minutes >= 30 else { return nil }
        return Double(observations)*60/minutes
    }
}

// The denominator includes periods with no offers. A scan alone never enters history.
struct LocalDemand {
    let stats:AreaStats
    var slots:[String:ForecastSlot] = [:]
    static func slot(_ date:Date,_ cal:Calendar) -> ForecastSlot {
        ForecastSlot(weekday:cal.component(.weekday,from:date),hour:cal.component(.hour,from:date)/2*2)
    }
    init(name:String, offers:[Offer], scans:[ScanEvent] = [], spans:[IdleSpan], now:Date, cal:Calendar = .current) {
        let key = AreaPin.key(name)
        let lower = cal.date(byAdding:.day,value:-84,to:now) ?? now
        let rows = offers.filter { AreaPin.key($0.area ?? "") == key && $0.observed >= lower && $0.observed <= now }
        let linked = Set(offers.compactMap(\.source))
        let unlogged = scans.filter {
            !linked.contains($0.source) && AreaPin.key($0.area) == key && $0.time >= lower && $0.time <= now
        }
        stats = AreaStats(offers:rows,scans:unlogged)
        let slices = spans.filter { $0.area == key && $0.end > lower && $0.start < now }
        for slice in slices {
            var start = max(lower,slice.start)
            let finish = min(now,slice.end)
            while start < finish {
                guard let hourEnd = cal.dateInterval(of:.hour,for:start)?.end, hourEnd > start else { break }
                let end = min(hourEnd,finish)
                let slot = Self.slot(start,cal)
                slots[slot.id,default:slot].minutes += end.timeIntervalSince(start)/60
                slots[slot.id,default:slot].days.insert(cal.startOfDay(for:start))
                start = end
            }
        }
        let seen = rows.map(\.observed) + unlogged.map(\.time)
        for time in seen where slices.contains(where:{ $0.start <= time && time <= $0.end }) {
            let key = Self.slot(time,cal).id
            slots[key]?.observations += 1
        }
    }
    func prediction(_ date:Date, cal:Calendar = .current) -> ForecastSlot {
        let slot = Self.slot(date,cal)
        return slots[slot.id] ?? slot
    }
}

struct PositionTip {
    let pin:AreaPin
    let km:Double
    let minutes:Int
    let expected:Double
    static func choose(origin:AreaPin, pins:[AreaPin], demand:[String:LocalDemand], at date:Date,
                       idle:Double, speed:Double, extra:Double, occupied:Bool) -> Self? {
        guard !occupied, idle >= 10, speed > 0,
              let current = demand[AreaPin.key(origin.area)]?.prediction(date).rate else { return nil }
        // Estimate the next 30 minutes after allowing for an approximate move.
        var best:Self?
        for pin in pins where pin.merchant == nil && pin.id != origin.id {
            let km = origin.location.km(to:pin.location)
            guard km > 0.1, km <= 5 else { continue }
            let travel = Int(ceil(km*(1+extra)*60/speed))
            guard travel <= 15, let slot = demand[AreaPin.key(pin.area)]?.prediction(date),
                  let rate = slot.rate, slot.observations >= 3 else { continue }
            let expected = rate*Double(30-travel)/60
            if expected > current/2 + 0.5 && expected > (best?.expected ?? 0) {
                best = Self(pin:pin,km:km,minutes:travel,expected:expected)
            }
        }
        return best
    }
}

struct LocalForecast:Decodable {
    struct Properties:Decodable { let timeseries:[Sample] }
    struct Sample:Decodable {
        struct Payload:Decodable {
            struct Observation:Decodable {
                struct Values:Decodable { let air_temperature:Double; let wind_speed:Double }
                let details:Values
            }
            struct Hour:Decodable {
                struct Rain:Decodable { let precipitation_amount:Double }
                let details:Rain
            }
            let instant:Observation
            let next_1_hours:Hour?
        }
        let time:Date
        let data:Payload
        var temperature:Double { data.instant.details.air_temperature }
        var wind:Double { data.instant.details.wind_speed * 3.6 }
        var rain:Double? { data.next_1_hours?.details.precipitation_amount }
    }
    let properties:Properties
    func current(_ now:Date) -> Sample? {
        properties.timeseries.last { $0.time <= now && now.timeIntervalSince($0.time) < 3600 }
    }
}

struct ScanEvent:Codable {
    let source:String
    let time:Date
    var area:String
    let platform:Platform
}

enum ZoneMatch {
    static func valid(age:Double, accuracy:Double) -> Bool {
        (-2...90).contains(age) && (0...180).contains(accuracy)
    }
    // Keep the current pin near a boundary to avoid switching areas on GPS jitter.
    static func match(_ p:Point, pins:[AreaPin], current:String) -> AreaPin {
        let areas = pins.filter { $0.merchant == nil }
        if let last = areas.first(where:{ AreaPin.key($0.area) == AreaPin.key(current) }),
           last.location.km(to:p) <= 0.45 { return last }
        if let closest = areas.min(by:{ $0.location.km(to:p) < $1.location.km(to:p) }),
           closest.location.km(to:p) <= 0.4 { return closest }
        let cell = Point(lat:(p.lat*200).rounded()/200,lon:(p.lon*200).rounded()/200)
        // The cell represents roughly 500 m. Never save the device fix itself.
        let existing = Set(areas.map { AreaPin.key($0.area) })
        var n = 1
        while existing.contains("zone \(n)") { n += 1 }
        return AreaPin(area:"Zone \(n)",location:cell)
    }
}

struct ReturnEstimate {
    let distance:Double
    let minutes:Int
    let gain:Double
    let extraTime:Int
    let hourly:Double

    init(home:Point,start:Point,finish:Point,trip:Offer,speed:Double,extra:Double,cost:Double) {
        let multiplier = 1 + max(0,extra)
        let before = start.km(to:home)*multiplier
        let after = finish.km(to:home)*multiplier
        let pace = 60/max(1,speed)
        distance = after
        minutes = Int(ceil(after*pace))
        gain = before-after
        extraTime = Int(ceil(trip.minutes+after*pace-before*pace))
        hourly = (trip.net-after*cost)*60/max(1,trip.minutes+after*pace)
    }
}

enum DropArea {
    // Only retain an existing area name. Never copy address lines from a scan.
    static func match(_ text:String,names:[String],route:RouteDetails) -> String? {
        guard !route.conflict, !route.addOn,route.suggestedDrops == 1,route.visibleDropLabels <= 1,
              (route.orders ?? 1) == 1 else { return nil }
        let lines = text.lowercased().components(separatedBy:.newlines)
        let markers = lines.indices.filter { i in
            lines[i].range(of:#"^\s*(?:customer\s+)?(?:drop[ -]?off|deliver to|destination)\b"#,options:.regularExpression) != nil
        }
        guard markers.count == 1,let index = markers.first else { return nil }
        // Driver cards sometimes show street and suburb on separate lines.
        // Stop before another pickup, action or unrelated offer summary.
        var destinationLines = [lines[index]]
        for line in lines.dropFirst(index+1).prefix(3) {
            if line.range(of:#"^\s*(?:pick[ -]?up|restaurant|merchant|store|accept|match|decline|delivery\s*\(|total|guaranteed|trip radar|orders?\b|\$|\d+\s*(?:km|min)\b)"#,options:.regularExpression) != nil { break }
            if !line.trimmingCharacters(in:.whitespaces).isEmpty { destinationLines.append(line) }
        }
        var matches:[String] = []
        for name in names {
            let key = AreaPin.key(name)
            guard key.count >= 3, !key.hasPrefix("zone ") else { continue }
            let pattern = #"\b"# + NSRegularExpression.escapedPattern(for:key) + #"\b(?=\s*(?:,?\s*nsw\b|,?\s*\d{4}\b|$))"#
            if destinationLines.contains(where:{ $0.range(of:pattern,options:.regularExpression) != nil }) { matches.append(name) }
        }
        return matches.count == 1 ? matches.first : nil
    }
}


// The unknown drop can be anywhere within the advertised trip distance.
// This is a scenario envelope, not a measured cycling route or guaranteed bound.
struct ReturnRange {
    let lowMinutes:Int
    let highMinutes:Int
    let lowHourly:Double
    let highHourly:Double

    init(home:Point,start:Point,trip:Offer,speed:Double,extra:Double,cost:Double) {
        let multiplier = 1 + max(0,extra)
        let direct = start.km(to:home)
        let reach = max(0,trip.km)*multiplier
        let near = max(0,direct-reach)*multiplier
        let far = (direct+reach)*multiplier
        let pace = 60/max(1,speed)
        lowMinutes = Int(ceil(near*pace))
        highMinutes = Int(ceil(far*pace))
        func rate(_ distance:Double) -> Double {
            (trip.net-distance*max(0,cost))*60/max(1,trip.minutes+distance*pace)
        }
        lowHourly = min(rate(near),rate(far))
        highHourly = max(rate(near),rate(far))
    }
}
