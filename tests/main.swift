import Foundation
let a = OfferFields.parse("$12.50\n2.8 km\n15 min")
precondition(a.pay == 12.5 && a.km == 2.8 && a.minutes == 15)
let b = OfferFields.parse("$12.50\n$4.00 peak pay\n2.8 km\n4 km")
precondition(b.pay == nil && b.km == nil && b.minutes == nil)
let c = OfferFields.parse("$7,50  1,2 km")
precondition(c.pay == 7.5 && c.km == 1.2)
precondition(OfferFields.parse("No offer").pay == nil)

let stack = OfferFields.parse("A$15.40 • 800 m • 2 deliveries • 12 mins")
precondition(stack.count == 2 && stack.km == 0.8 && stack.minutes == 12 && !stack.uncertain)
precondition(OfferFields.parse("$8.50 1.2km 10–20 min").uncertain)
precondition(OfferFields.parse("$8.50 1.2km 10 min 22 min").uncertain)
precondition(OfferFields.parse("$8.501 1.2km").pay == nil)
let now = Date()
var o = Offer(pay: 14.50, km: 2.4, minutes: 17, accepted: true, completed: true, vehicle: "E-bike", cost: 0.73)
let q = Quote(offer: o, target: 35, floorKM: 1.5)
precondition(q.grade == 2 && q.limit == 23 && q.margin == 6 && abs(q.hourly - 48.6) < 0.01)
precondition(Quote(offer:o,target:55,floorKM:1).grade == 1)
precondition(Quote(offer:o,target:35,floorKM:10).grade == 0)
let pass = Pass(start:now,price:30,allowance:200,used:0,hours:72)
precondition(pass.active(now) && !pass.active(pass.end) && pass.rides([o]).count == 1)
o.vehicle = "Car"
precondition(pass.rides([o]).isEmpty)
let session = Session(start: now, end: now.addingTimeInterval(1800))
precondition(session.seconds(in: DateInterval(start:now.addingTimeInterval(600), duration:1800)) == 1200)
let legacy = #"{"id":"04462840-AC25-4FDD-AB04-0D4A64A20AE2","date":0,"pay":10,"km":2,"minutes":15,"accepted":true,"completed":true}"#
let old = try JSONDecoder().decode(Offer.self, from: Data(legacy.utf8))
precondition(old.drops == 1 && old.net == 10)
print("Parser, pricing, rental, shift and migration tests passed")

var link = URLComponents()
link.scheme = "dashiq"; link.host = "offer"
let sample = "$12.50\n2.8 km\n15 min\nA&B + 50%"
link.queryItems = [URLQueryItem(name:"text",value:sample)]
precondition(ShortcutOffer.text(from:link.url!) == sample)
precondition(ShortcutOffer.text(from:URL(string:"dashiq://other?text=hi")!) == nil)
precondition(ShortcutOffer.text(from:URL(string:"dashiq://offer")!) == nil)
print("Shortcut URL handoff tests passed")

precondition(old.service == .doorDash)
o.platform = .uber
let restored = try JSONDecoder().decode(Offer.self, from: JSONEncoder().encode(o))
precondition(restored.service == .uber)
precondition(Platform.detect("DoorDash") == .doorDash)
precondition(Platform.detect("UBER EATS") == .uber)
precondition(Platform.detect("Uber Driver · Dasher") == .unknown)
precondition(Platform.detect("Delivery $15") == .unknown)
let dd = LiveOffer("DoorDash\n$12.50 Guaranteed (incl. tips)\n2.8 km\nAccept")
let ue = LiveOffer("Uber Eats\nDelivery\n$11.40\n17 min (3.1 km) total\nMatch")
precondition(dd?.platform == .doorDash && dd?.minutes == nil && ue?.platform == .uber && ue?.minutes == 17)
precondition(LiveOffer("$20.00\n5 km") == nil)
precondition(LiveOffer("Delivery $9 $3 2km\nAccept") == nil)
precondition(LiveOffer("Delivery $9 2km 4km\nAccept") == nil)
var gate = LiveGate()
func check(_ frame: LiveOffer?, _ seconds: Double) -> LiveOffer? {
    gate.read(frame, at: now.addingTimeInterval(seconds))
}
precondition(check(dd,0) == nil && check(dd,1) == dd && check(dd,2) == nil)
precondition(check(ue,3) == nil && check(nil,4) == nil && check(ue,5) == nil && check(ue,6) == ue)
precondition(check(dd,7) == nil && check(dd,8) == nil)
precondition(check(dd,60) == nil && check(dd,61) == dd)
print("Live offer filter, repeated frames and migration passed")

let multi = LiveOffer("DoorDash\n$18.40\n4.2 km\n24 min\n2 orders\n2 pickups\nPickup 1: Bento House\nPickup 2: Northside Tea\n2 drop-offs\nAccept 35")
precondition(multi?.route.names == ["Bento House","Northside Tea"])
precondition(multi?.route.stops == 2 && multi?.route.orders == 2 && multi?.route.pickups == 2)
precondition(multi?.needsCheck == false)
let shared = RouteDetails("Pickup\nBento House\n2 orders\n1 drop-off")
precondition(shared.names == ["Bento House"] && shared.orders == 2 && shared.stops == 1 && shared.suggestedDrops == 1)
let bundle = RouteDetails("Delivery (2)\nPickup at Bento House\nDrop off\nCustomer")
precondition(bundle.stops == nil && bundle.orders == 2 && bundle.names == ["Bento House"])
precondition(RouteDetails("2 drop-offs\n3 drop-offs").conflict)
precondition(RouteDetails("Pickup\n15 Orchard Road\nDrop off\nUnit 3").names.isEmpty)
precondition(RouteDetails("Pickup: KFC\nPickup: KFC").names == ["KFC"])
precondition(RouteDetails("10 orders").conflict)
precondition(RouteDetails("Add to route\n+$4.50").addOn)
precondition(LiveOffer("DoorDash\nDelivery $9.50\n3 km\nLog accept") == nil)
precondition(LiveOffer("Uber Eats\n$7\n2 km\nMatch\nMatch") == nil)
precondition(dd?.needsCheck == true && dd?.route.stops == nil)
precondition(OfferFields.parse("$\n12.50\n2 km").pay == 12.5)
print("Merchant, batch, privacy and action tests passed")
let partial = RouteDetails("Pickup\nBento House\nCustomer dropoff\nBurger Place\nCustomer drop-off")
precondition(partial.visibleDropLabels == 2 && partial.stops == nil && partial.suggestedDrops == 2)
precondition(partial.names == ["Bento House"])
precondition(RouteDetails("1 drop\nCustomer dropoff\nCustomer dropoff").conflict)
let secondDemo = LiveOffer("Uber Eats\nDelivery\n$11.70\n22 min (3.3 km) total\n1 drop\nPickup: Orchard Pizza\nMatch")
precondition(secondDemo?.route.names == ["Orchard Pizza"] && secondDemo?.route.stops == 1)
let door1 = LiveReading(offer:multi!, time:now.addingTimeInterval(-25))
let door2 = LiveReading(offer:dd!, time:now.addingTimeInterval(-8))
let uber1 = LiveReading(offer:ue!, time:now.addingTimeInterval(-6))
let uber2 = LiveReading(offer:secondDemo!, time:now)
let four = LiveReading.visible([door1,uber1,door2,uber2],now:now,logged:[])
precondition(four.count == 4)
precondition(LiveReading.focus(four,now:now,occupied:false).map(\.id) == [uber2.id,door2.id])
precondition(LiveReading.focus(four,now:now,occupied:true).count == 1)
precondition(LiveReading.focus(four,now:now.addingTimeInterval(23),occupied:false).count == 1)
precondition(LiveReading.focus([uber2,uber1],now:now,occupied:false).count == 1)
let remaining = LiveReading.visible(four,now:now,logged:[door2.id.uuidString,door1.id.uuidString])
precondition(remaining.count == 2 && LiveReading.focus(remaining,now:now,occupied:false).count == 1)
precondition(LiveReading.visible(four,now:now.addingTimeInterval(60),logged:[]).isEmpty)
print("Cross-platform comparison, four offers, logged and stale scans passed")

let stamp = ISO8601DateFormatter().date(from:"2026-12-16T08:30:00Z")!
var idleClock = IdleClock()
idleClock.sync(now:stamp,area:"Chatswood",working:true,occupied:false)
idleClock.sync(now:stamp.addingTimeInterval(600),area:"North",working:true,occupied:false)
idleClock.sync(now:stamp.addingTimeInterval(900),area:"North",working:true,occupied:true)
precondition(idleClock.since == nil && idleClock.spans.count == 2)
idleClock.sync(now:stamp.addingTimeInterval(1800),area:"North",working:true,occupied:false)
idleClock.paused = true
idleClock.sync(now:stamp.addingTimeInterval(2100),area:"North",working:true,occupied:false)
precondition(idleClock.minutes(from:stamp,to:stamp.addingTimeInterval(2800)) == 20)
let clockCopy = try JSONDecoder().decode(IdleClock.self,from:JSONEncoder().encode(idleClock))
precondition(clockCopy.paused && clockCopy.spans.first?.area == "chatswood")

let startSlot = Calendar.current.date(bySettingHour:12,minute:0,second:0,of:stamp)!
let earlier = Calendar.current.date(byAdding:.day,value:-7,to:startSlot)!
let anchor = startSlot.addingTimeInterval(2400)
let intervals = ["north","chatswood"].flatMap { name in
    [earlier,startSlot].map { IdleSpan(area:name,start:$0,end:$0.addingTimeInterval(1800)) }
}
let entries = (1...6).map { i in
    Offer(date:startSlot.addingTimeInterval(Double(i*100)),pay:12,km:2,minutes:15,accepted:true,completed:true,area:"North",cost:1,wait:4,platform:i == 1 ? .uber : .doorDash)
}
let north = LocalDemand(name:"North",offers:entries,spans:intervals,now:anchor)
let south = LocalDemand(name:"Chatswood",offers:entries,spans:intervals,now:anchor)
precondition(north.prediction(anchor).rate == 6 && south.prediction(anchor).rate == 0)
precondition(north.prediction(anchor.addingTimeInterval(7200)).rate == nil)
precondition(north.stats.meanWait == 4 && north.stats.hourly == 44 && north.stats.platform(.uber).net == 11)
let origin = AreaPin(area:"Chatswood",location:.chatswood)
let nearby = AreaPin(area:"North",location:Point(lat:-33.79,lon:151.181))
func relocation(_ minutes:Double,_ occupied:Bool) -> PositionTip? {
    PositionTip.choose(origin:origin,pins:[origin,nearby],demand:["north":north,"chatswood":south],at:anchor,idle:minutes,speed:18,extra:0.2,occupied:occupied)
}
precondition(relocation(9,false) == nil && relocation(15,true) == nil && relocation(10,false)?.pin.id == nearby.id)
let sampleWeather = #"{"properties":{"timeseries":[{"time":"2026-12-16T08:00:00Z","data":{"instant":{"details":{"air_temperature":23.1,"wind_speed":5}},"next_1_hours":{"details":{"precipitation_amount":0.7}}}}]}}"#
let weatherDecoder = JSONDecoder()
weatherDecoder.dateDecodingStrategy = .iso8601
let report = try weatherDecoder.decode(LocalForecast.self,from:Data(sampleWeather.utf8))
precondition(report.current(stamp)?.wind == 18 && report.current(stamp)?.rain == 0.7)
precondition(report.current(stamp.addingTimeInterval(3600)) == nil)
print("Map history, idle clock, quiet windows, location comparison and forecast decoding passed")

let scan = ScanEvent(source:"scan1",time:entries[0].date,area:"North",platform:.uber)
var linked = entries[0]
linked.source = scan.source
let linkedHistory = LocalDemand(name:"North",offers:[linked],scans:[scan],spans:intervals,now:anchor)
precondition(linkedHistory.stats.offerCount == 1 && linkedHistory.prediction(anchor).observations == 1)
let scanOnly = LocalDemand(name:"North",offers:[],scans:[scan],spans:intervals,now:anchor)
precondition(scanOnly.stats.net == 0 && scanOnly.stats.offerCount == 1 && scanOnly.stats.platform(.uber).offerCount == 1)
precondition(!ZoneMatch.valid(age:91,accuracy:10) && !ZoneMatch.valid(age:3,accuracy:1000))
precondition(ZoneMatch.match(.chatswood,pins:[origin],current:"Chatswood").id == origin.id)
let farFix = Point(lat:-33.81123,lon:151.19122)
let newZone = ZoneMatch.match(farFix,pins:[origin],current:"Chatswood")
precondition(newZone.location != farFix && newZone.location.km(to:farFix) < 0.4)
precondition(ZoneMatch.match(farFix,pins:[origin,newZone],current:"").id == newZone.id)

let pathText = "DoorDash\n$12.50\n2 km\nPickup: Bistro\nDrop off\nNorth NSW 2000\nAccept"
let pathCard = LiveOffer(pathText,areas:["North","South"])
precondition(pathCard?.destination == "North")
precondition(LiveOffer(pathText+"\n2 deliveries",areas:["North"])?.destination == nil)
precondition(LiveOffer(pathText,areas:["South"])?.destination == nil)
precondition(LiveOffer(pathText.replacingOccurrences(of:"Drop off",with:"Pickup"),areas:["North"])?.destination == nil)
let toward = ReturnEstimate(home:origin.location,start:nearby.location,finish:origin.location,trip:linked,speed:18,extra:0.2,cost:0)
let away = ReturnEstimate(home:origin.location,start:origin.location,finish:nearby.location,trip:linked,speed:18,extra:0.2,cost:0.1)
precondition(toward.minutes == 0 && toward.gain > 0 && away.gain < 0 && away.hourly < toward.hourly)
print("Smart location, private drop-area matching and ride-home rates passed")

let unknownReturn = ReturnRange(home:origin.location,start:nearby.location,trip:linked,speed:18,extra:0.2,cost:0.1)
precondition(unknownReturn.lowMinutes >= 0 && unknownReturn.highMinutes >= unknownReturn.lowMinutes)
precondition(unknownReturn.highHourly >= unknownReturn.lowHourly)
let fromHome = ReturnRange(home:origin.location,start:origin.location,trip:linked,speed:18,extra:0.2,cost:0)
precondition(fromHome.lowMinutes == 0 && fromHome.highMinutes > 0)
precondition(abs(fromHome.highHourly-linked.net*60/linked.minutes) < 0.001)
print("Unknown destination return scenarios passed")

let multilineDrop = "DoorDash\n$12.50\n2 km\nPickup: Bistro\nDrop off\n12 Example Street\nNorth NSW 2000\nAccept"
precondition(LiveOffer(multilineDrop,areas:["North","South"])?.destination == "North")
let wrongDrop = "DoorDash\n$12.50\n2 km\nDrop off\nUnknown\nPickup: North\nAccept"
precondition(LiveOffer(wrongDrop,areas:["North"])?.destination == nil)
print("Multi-line destination text and pickup separation passed")
