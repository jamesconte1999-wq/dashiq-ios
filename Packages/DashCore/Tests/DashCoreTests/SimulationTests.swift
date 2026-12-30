import Foundation
import Testing
@testable import DashCore

/// Plays out thousands of simulated hours to check that the acceptance rule earns more than the alternatives.
@Suite struct SimulationTests {
    struct Generator { var state: UInt64
        mutating func next() -> Double { state = state &* 6364136223846793005 &+ 1442695040888963407; return Double((state ^ (state >> 29)) >> 11) / Double(1 << 53) }
    }
    static func offers(_ n: Int, seed: UInt64) -> [Reservation.Payoff] {
        var g = Generator(state: seed)
        return (0..<n).map { _ in
            let minutes = 12 + g.next() * 30, hourly = 18 + 34 * (g.next() + g.next()) / 2
            return .init(net: hourly * minutes / 60, minutes: minutes)
        }
    }
    /// Net pay per hour online when `accept` decides. Offers arrive at random while waiting.
    static func earn(_ rate: Double, _ list: [Reservation.Payoff], seed: UInt64, _ accept: (Reservation.Payoff) -> Bool) -> Double {
        var g = Generator(state: seed), clock = 0.0, money = 0.0
        for o in list {
            clock += -log(max(1e-9, g.next())) * 60 / rate
            if accept(o) { clock += o.minutes; money += o.net }
        }
        return money * 60 / clock
    }
    @Test(arguments: [1.5, 3.0, 6.0, 10.0]) func beatsFixedThresholds(_ rate: Double) {
        let past = Self.offers(300, seed: 11), future = Self.offers(20_000, seed: 99)
        let worth = Reservation.solve(offersPerHour: rate, payoffs: past)
        let ours = Self.earn(rate, future, seed: 5) { $0.net >= worth * $0.minutes / 60 }
        let all = Self.earn(rate, future, seed: 5) { _ in true }
        let fixed = Self.earn(rate, future, seed: 5) { $0.net * 60 / $0.minutes >= 35 }
        print(String(format: "SIM %.1f offers/h: learned rule $%.2f/h, accept all $%.2f/h, fixed $35 rule $%.2f/h", rate, ours, all, fixed))
        #expect(ours >= all * 0.995 && ours >= fixed * 0.995)
        #expect(abs(ours - worth) / worth < 0.08, "the solved rate is what the policy then earns")
    }
}
