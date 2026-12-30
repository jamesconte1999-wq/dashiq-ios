import Foundation

/// Journal mutations for one offer ID. Duplicate or out-of-order events leave the ledger unchanged.
extension Journal {
    /// Marks `id` accepted. A second accept, or an accept while another trip is open, is ignored.
    @discardableResult
    public mutating func acceptOffer(_ id: UUID, at now: Date, why: String, automatic: Bool) -> Bool {
        guard let i = offers.firstIndex(where: { $0.id == id }) else { return false }
        guard offers[i].status != .accepted, offers[i].status != .completed, offers[i].status != .cancelled else { return false }
        guard active == nil else { return false }
        offers[i].status = .accepted
        offers[i].milestones.accepted = now
        offers[i].log("Accepted. \(why)", at: now, automatic: automatic)
        return true
    }

    /// Records a decline or expiry for a still-undecided offer.
    @discardableResult
    public mutating func settleOffer(_ id: UUID, as status: Offer.Status, at now: Date, why: String, automatic: Bool) -> Bool {
        guard status == .declined || status == .expired else { return false }
        guard let i = offers.firstIndex(where: { $0.id == id }), offers[i].status == .seen else { return false }
        offers[i].status = status
        offers[i].log(why, at: now, automatic: automatic)
        return true
    }

    /// Moves the named trip along and records wait time once, from arrival to collection.
    @discardableResult
    public mutating func reach(_ stage: Stage, offer id: UUID, at now: Date, why: String, automatic: Bool) -> Bool {
        guard let i = offers.firstIndex(where: { $0.id == id }), offers[i].isActive else { return false }
        switch stage {
        case .atPickup:
            offers[i].milestones.atPickup = offers[i].milestones.atPickup ?? now
        case .toDropoff:
            let arrived = offers[i].milestones.atPickup
            offers[i].milestones.collected = offers[i].milestones.collected ?? now
            if let arrived, offers[i].waitMinutes == nil {
                offers[i].waitMinutes = max(0, (now.timeIntervalSince(arrived) / 60 * 10).rounded() / 10)
            }
        case .atDropoff:
            offers[i].milestones.atDropoff = now
        default:
            break
        }
        let label = ["atPickup": "Arrived at the restaurant", "toDropoff": "Order collected", "atDropoff": "At the customer"][stage.rawValue, default: stage.rawValue]
        offers[i].log(label + ". \(why)", at: now, automatic: automatic)
        return true
    }

    /// Completes the named trip. Pay, finish time and engaged minutes are written once.
    @discardableResult
    public mutating func completeOffer(_ id: UUID, pay: Double?, at now: Date, why: String, automatic: Bool) -> Bool {
        guard let i = offers.firstIndex(where: { $0.id == id }), offers[i].isActive else { return false }
        offers[i].status = .completed
        offers[i].finished = now
        if let start = offers[i].milestones.accepted {
            offers[i].actualMinutes = max(1, (now.timeIntervalSince(start) / 60).rounded())
        }
        if let pay { offers[i].pay = pay }
        offers[i].log("Delivered, \(Format.money(offers[i].pay))\(pay == nil ? " as offered" : ""). \(why)", at: now, automatic: automatic)
        return true
    }

    /// Cancels the named trip. Cancelled pay is kept off the earnings totals.
    @discardableResult
    public mutating func cancelOffer(_ id: UUID, at now: Date, why: String) -> Bool {
        guard let i = offers.firstIndex(where: { $0.id == id }), offers[i].isActive else { return false }
        offers[i].status = .cancelled
        offers[i].log(why, at: now)
        return true
    }
}
