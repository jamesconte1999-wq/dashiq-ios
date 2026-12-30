import Foundation
let a = OfferFields.parse("$12.50\n2.8 km\n15 min")
precondition(a.pay == 12.5 && a.km == 2.8 && a.minutes == 15)
let b = OfferFields.parse("$12.50\n$4.00 peak pay\n2.8 km\n4 km")
precondition(b.pay == nil && b.km == nil && b.minutes == nil)
let c = OfferFields.parse("$7,50  1,2 km")
precondition(c.pay == 7.5 && c.km == 1.2)
precondition(OfferFields.parse("No offer").pay == nil)
print("Offer parser tests passed")
