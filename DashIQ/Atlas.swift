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
    var completed:[Offer] { offers.filter(\.completed) }
    var net:Double { completed.reduce(0) { $0 + $1.net } }
    var hourly:Double? {
        let minutes = completed.reduce(0) { $0 + $1.duration }
        return minutes > 0 ? net*60/minutes : nil
    }
    var waits:[Double] { completed.compactMap(\.wait) }
    var meanWait:Double? { waits.isEmpty ? nil : waits.reduce(0,+)/Double(waits.count) }
    func platform(_ p:Platform) -> AreaStats { AreaStats(offers:offers.filter { $0.service == p }) }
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
    init(name:String, offers:[Offer], spans:[IdleSpan], now:Date, cal:Calendar = .current) {
        let key = AreaPin.key(name)
        let lower = cal.date(byAdding:.day,value:-84,to:now) ?? now
        let rows = offers.filter { AreaPin.key($0.area ?? "") == key && $0.date >= lower && $0.date <= now }
        stats = AreaStats(offers:rows)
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
        for row in rows where slices.contains(where:{ $0.start <= row.date && row.date <= $0.end }) {
            let key = Self.slot(row.date,cal).id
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
