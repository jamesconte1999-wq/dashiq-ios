import Foundation

struct ProfitModel {
    let speed: Double
    let wait: Double
    let extraDistance: Double
    let costPerKM: Double
    let target: Double
    let minPayPerKM: Double

    func minutes(for km: Double) -> Double {
        ceil(max(1, km * (1 + extraDistance) / max(1, speed) * 60 + wait))
    }
    func netPay(_ offer: Offer) -> Double { offer.pay - offer.km * (1 + extraDistance) * costPerKM }
    func netHourly(_ offer: Offer) -> Double { netPay(offer) * 60 / max(0.1, offer.minutes) }
    func verdict(_ offer: Offer) -> String {
        if netHourly(offer) >= target && offer.perKM >= minPayPerKM { return "STRONG OFFER" }
        if netHourly(offer) >= target * 0.8 && offer.perKM >= minPayPerKM * 0.8 { return "BORDERLINE" }
        return "BELOW TARGET"
    }
    static func saved(_ defaults: UserDefaults = .standard) -> Self {
        func bounded(_ key: String, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
            guard let value = defaults.object(forKey: key) as? NSNumber, value.doubleValue.isFinite else { return fallback }
            return min(range.upperBound, max(range.lowerBound, value.doubleValue))
        }
        let car = defaults.string(forKey: "vehicle") == "Car"
        return Self(speed: car ? bounded("carSpeed", 25, 10...60) : bounded("bikeSpeed", 18, 8...30),
                    wait: bounded("pickupWait", 5, 1...20),
                    extraDistance: bounded("extraDistance", 0.2, 0...1),
                    costPerKM: car ? bounded("costCar", 0.35, 0...2) : bounded("costBike", 0, 0...2),
                    target: bounded("target", 35, 15...100),
                    minPayPerKM: bounded("minimumPayPerKM", 1.5, 0.5...5))
    }
    func quickMessage(_ raw: String) -> String {
        let text = raw.lowercased()
        // Require a plausible offer context as well as unambiguous numbers.
        let context = ["accept", "decline", "delivery offer", "new offer", "guaranteed", "deliver by"].contains { text.contains($0) }
        let parsed = OfferFields.parse(raw)
        guard context, let pay = parsed.pay, let km = parsed.km,
              pay.isFinite, km.isFinite, pay > 0, pay <= 1000, km > 0, km <= 100 else {
            return "DashIQ could not verify the offer. Check payout and distance manually."
        }
        // Always model duration for quick scan rather than confusing a timer or pickup ETA with total time.
        let duration = minutes(for: km)
        let offer = Offer(pay: pay, km: km, minutes: duration)
        let dollars = pay.formatted(.number.precision(.fractionLength(2)))
        let hourly = Int(netHourly(offer).rounded())
        return "\(verdict(offer).capitalized). \(dollars) dollars, \(km.formatted(.number.precision(.fractionLength(1)))) kilometres. Estimated \(hourly) dollars per hour after variable travel costs, \(Int(duration)) minutes. Check the offer."
    }
}
