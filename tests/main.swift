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
precondition(LiveOffer("Delivery $9 $3 2km Accept") == nil)
precondition(LiveOffer("Delivery $9 2km 4km Accept") == nil)
var gate = LiveGate()
func check(_ frame: LiveOffer?, _ seconds: Double) -> LiveOffer? {
    gate.read(frame, at: now.addingTimeInterval(seconds))
}
precondition(check(dd,0) == nil && check(dd,1) == dd && check(dd,2) == nil)
precondition(check(ue,3) == nil && check(nil,4) == nil && check(ue,5) == nil && check(ue,6) == ue)
precondition(check(dd,7) == nil && check(dd,8) == nil)
precondition(check(dd,60) == nil && check(dd,61) == dd)
print("Live offer filter, repeated frames and migration passed")
