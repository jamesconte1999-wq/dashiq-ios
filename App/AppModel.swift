import DashCore
import Foundation
import Observation
import SwiftUI
import UIKit

struct LiveCard: Identifiable, Equatable {
    var offer: LiveOffer
    var picture: Analyst.Picture?
    /// Set once the card has left the screen.
    var gone: Date?
    var id: UUID { offer.id }
    static func == (a: LiveCard, b: LiveCard) -> Bool { a.offer == b.offer && a.gone == b.gone && a.picture == b.picture }
}

struct HeatCell: Identifiable {
    var cell: Cell
    var level: Double
    var label: String
    var evidence: Evidence
    var id: Cell { cell }
}

enum MapLayer: String, CaseIterable, Identifiable {
    case demand = "Demand", earnings = "Earnings", offers = "Offers", clear = "Clear map"
    var id: String { rawValue }
    var symbol: String { [.demand: "flame.fill", .earnings: "dollarsign.circle.fill", .offers: "mappin.circle.fill", .clear: "map"][self]! }
    var caption: String {
        switch self {
        case .demand: "Expected offers per waiting hour right now. Your history, or a typical pattern where marked."
        case .earnings: "Net pay per trip hour, by where the offer arrived. Your completed trips only."
        case .offers: "Offers seen in the last 14 days, by where you were."
        case .clear: "Map only."
        }
    }
}

/// Owns all state and turns events into changes. Views read it and call its verbs.
@MainActor @Observable final class AppModel {
    static let shared = AppModel()

    private(set) var journal: Journal
    var preferences: Preferences { didSet { if preferences != oldValue { persist(); configureServices(); replan() } } }
    private(set) var lifecycle: Lifecycle
    private(set) var home: Point?
    private(set) var cards: [LiveCard] = []
    private(set) var question: Lifecycle.Question?
    private(set) var advice: Advice?
    private(set) var here: OfferRate?
    private(set) var heat: [HeatCell] = []
    private(set) var spots: [Place] = []
    private(set) var signals: [PlatformSignal] = []
    private(set) var worth = 0.0
    private(set) var guide: [Point] = []
    private(set) var undo: (text: String, state: Store.State, until: Date)?
    /// Set while the latest save has failed. Shown until a save succeeds.
    private(set) var saveProblem: String?
    var layer = MapLayer.demand { didSet { if layer != oldValue { replan() } } }
    var notice: String?
    var showShortcutHelp = false
    var isDemo = false

    let capture = CaptureService()
    let location = LocationService()
    let weather = WeatherService()
    let speech = SpeechService()
    let activity = ActivityService()
    let prompts = PromptService()
    let analyst = Analyst()
    private let search = PlaceSearch()
    private var store: Store
    private var lessons: Lessons
    private var demand: Demand?
    private var scenes: [UUID: (MapMarks?, Double, [TextBox])] = [:]
    private var spoken: [UUID: Verdict] = [:]
    private var planned = (at: Date.distantPast, cell: Cell?.none)
    private var planning: Task<Void, Never>?
    private var clock: Task<Void, Never>?
    private var lastOfferActivity = Date.distantPast

    init(store: Store = Store()) {
        self.store = store
        let state = store.load()
        journal = state.journal; preferences = state.preferences; lifecycle = state.lifecycle
        lessons = Lessons(state.journal, preferences: state.preferences, now: Date())
        home = store.loadHome()
        notice = store.note
        capture.onEvent = { [weak self] in self?.receive($0) }
        location.onMove = { [weak self] p, v in self?.moved(p, v) }
        prompts.onAnswer = { [weak self] id, action in self?.answered(id, action) }
        prompts.prepare()
        store.onSaveResult = { [weak self] problem in self?.saved(problem) }
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                self?.tick()
            }
        }
        if store.note != nil { persist(now: true) }
        configureServices()
        replan()
    }

    // MARK: Derived

    var shift: Shift? { journal.shift }
    var onShift: Bool { shift != nil }
    var isPaused: Bool { shift?.pausedSince != nil }
    var trip: Offer? { journal.active }
    var me: Point? { location.recent }
    var gazetteer: Gazetteer { analyst.gazetteer }
    var placeName: String { me.flatMap { gazetteer.suburb(at: $0)?.name } ?? preferences.baseName ?? "your area" }
    var today: DateInterval { let s = Demand.sydney.startOfDay(for: Date()); return DateInterval(start: s, end: Demand.sydney.date(byAdding: .day, value: 1, to: s)!) }
    var todaySummary: Summary { Summary(journal, period: today, now: Date()) }
    var shiftSummary: Summary? { shift.map { Summary(journal, period: DateInterval(start: $0.start, end: Date().addingTimeInterval(1)), now: Date()) } }
    var waitingSince: Date? {
        guard onShift, !isPaused, trip == nil else { return nil }
        let last = journal.offers.last { $0.isDone }?.finished ?? .distantPast
        return max(last, shift!.start, shift!.breaks.last?.end ?? .distantPast)
    }
    /// Offers worth showing: on screen now, or gone for under 75 seconds and still undecided.
    var visibleCards: [LiveCard] {
        let now = Date()
        return cards.filter { c in
            let status = journal.offers.first { $0.id == c.id }?.status ?? .seen
            guard status == .seen else { return false }
            return c.gone.map { now.timeIntervalSince($0) < 75 } ?? true
        }
    }
    var comparison: Decision.Comparison? {
        let ready = visibleCards.filter { $0.picture != nil && !$0.offer.addOn }
        guard trip == nil, let a = ready.last, let b = ready.dropLast().last(where: { $0.offer.platform != a.offer.platform && $0.offer.expires.map { $0 > Date() } ?? true }) else { return nil }
        return Decision.compare((a.offer, a.picture!.assessment), (b.offer, b.picture!.assessment))
    }
    /// An offer that arrived during a delivery. Usually an add-on from the same app.
    var addOn: LiveCard? { trip == nil ? nil : cards.last { c in c.offer.addOn && c.gone.map { Date().timeIntervalSince($0) < 180 } ?? true } }
    var pendingOffer: Offer? { lifecycle.pendingOffer.flatMap { id in journal.offers.first { $0.id == id } } }
    var activePass: RidePass? { journal.passes.last { $0.active(Date()) } }

    func context() -> DecisionContext {
        var c = DecisionContext(now: Date(), me: me ?? preferences.base, home: home, preferences: preferences, lessons: lessons, demand: demand, spots: spots, router: analyst.router)
        c.earnedToday = todaySummary.gross
        c.slowdown = weather.sky?.slowdown ?? 1
        c.passMinutes = activePass?.remaining
        return c
    }

    // MARK: Shift

    func startShift() {
        guard shift == nil else { return }
        let now = Date()
        journal.shifts.append(Shift(start: now))
        if preferences.shiftFee > 0, activePass == nil { journal.expenses.append(Expense(date: now, amount: preferences.shiftFee)) }
        if preferences.nudges { prompts.authorise() }
        changed(); configureServices(); replan()
        capture.start()
        Haptics.tap()
    }
    func endShift() {
        guard let i = journal.shifts.indices.last, journal.shifts[i].end == nil else { return }
        let now = Date()
        if let since = journal.shifts[i].pausedSince { journal.shifts[i].breaks.append(DateInterval(start: since, end: max(since, now))); journal.shifts[i].pausedSince = nil }
        journal.shifts[i].end = now
        capture.stop(); speech.stop(); cards = []; question = nil; lifecycle.dismissed()
        if preferences.mode == .home { preferences.mode = .maximise }
        preferences.finishBy = nil
        changed(); configureServices()
    }
    func togglePause() {
        guard let i = journal.shifts.indices.last, journal.shifts[i].end == nil else { return }
        let now = Date()
        if let since = journal.shifts[i].pausedSince {
            journal.shifts[i].breaks.append(DateInterval(start: since, end: max(since, now))); journal.shifts[i].pausedSince = nil
            capture.start()
        } else { journal.shifts[i].pausedSince = now; capture.stop() }
        changed(); configureServices(); replan()
    }

    // MARK: Screen events

    private func receive(_ event: ScreenEvent) {
        let now = Date()
        switch event {
        case .offer(.confirmed(let live), let marks, let aspect, let labels):
            lastOfferActivity = now
            scenes[live.id] = (marks, aspect, labels)
            if trip == nil { perform(lifecycle.offerAppeared(at: now)) }
            cards.removeAll { $0.id == live.id }
            cards.append(LiveCard(offer: live))
            if cards.count > 6 { cards.removeFirst(cards.count - 6) }
            analyse(live, announce: true)
        case .offer(.refined(let live), let marks, let aspect, let labels):
            lastOfferActivity = now
            if marks != nil { scenes[live.id] = (marks, aspect, labels) }
            if let i = cards.firstIndex(where: { $0.id == live.id }) { cards[i].offer = live; cards[i].gone = nil } else { cards.append(LiveCard(offer: live)) }
            analyse(live, announce: false)
        case .offer(.ended(let live, let why), _, _, _):
            if let i = cards.firstIndex(where: { $0.id == live.id }) { cards[i].gone = now }
            scenes[live.id] = nil
            if let record = journal.offers.first(where: { $0.id == live.id }), record.status == .seen { perform(lifecycle.offerLeft(record, ending: why, me: me, at: now)) }
        case .stage(let reading, let text):
            perform(lifecycle.screen(reading, text: text, at: now))
        case .signals(let list):
            signals = signals.filter { old in now.timeIntervalSince(old.at) < 5400 && !list.contains { $0.place.name == old.place.name } } + list
            replan()
        }
        updateActivity()
    }

    private func analyse(_ live: LiveOffer, announce: Bool, extra: [ResolvedPlace] = []) {
        let c = context(), j = journal, a = analyst, scene = scenes[live.id]
        Task {
            let picture = await Task.detached(priority: .userInitiated) {
                a.picture(live, journal: j, marks: scene?.0, aspect: scene?.1 ?? 2.17, labels: scene?.2 ?? [], extra: extra, context: c)
            }.value
            guard let i = cards.firstIndex(where: { $0.id == live.id }), cards[i].offer.frames <= live.frames || !announce else { return }
            cards[i].picture = picture
            record(live, picture)
            if announce { self.announce(live, picture.assessment) }
            else if let before = spoken[live.id], before != picture.assessment.verdict, preferences.speakUpdates, preferences.speak, trip == nil {
                spoken[live.id] = picture.assessment.verdict
                speech.say("Update. " + picture.assessment.verdict.title + ".")
            }
            updateActivity()
            if extra.isEmpty, preferences.searchPlaces, !isDemo, let me = c.me, picture.pickups.count < live.merchants.count {
                var found: [ResolvedPlace] = []
                for name in live.merchants where !picture.pickups.contains(where: { Names.similarity($0.name, name) > 0.7 }) {
                    if let hit = await search.find(name, near: me) { found.append(hit) }
                }
                if !found.isEmpty, let latest = cards.first(where: { $0.id == live.id })?.offer { analyse(latest, announce: false, extra: found) }
            }
        }
    }

    private func record(_ live: LiveOffer, _ picture: Analyst.Picture) {
        // An add-on is an increment, not an offer in its own right. It would distort every average.
        guard !live.addOn else { return }
        let fresh = analyst.record(live, picture: picture, me: me, preferences: preferences)
        if let i = journal.offers.firstIndex(where: { $0.id == live.id }) {
            // Later frames may improve the reading, but never after a decision has been recorded.
            guard journal.offers[i].status == .seen else { return }
            var merged = fresh
            merged.trail = journal.offers[i].trail; merged.origin = journal.offers[i].origin ?? fresh.origin; merged.area = journal.offers[i].area ?? fresh.area
            journal.offers[i] = merged
        } else { journal.offers.append(fresh) }
        persist()
    }

    private func announce(_ live: LiveOffer, _ a: Assessment) {
        spoken[live.id] = a.verdict
        Haptics.verdict(a.verdict)
        guard preferences.speak else { return }
        if trip != nil {
            speech.say(live.addOn ? Voice.offer(live, a, mode: preferences.mode) : "\(live.platform.spoken) offer while you are delivering. Finish this trip first.", urgent: true)
            return
        }
        speech.say(Voice.offer(live, a, mode: preferences.mode), urgent: true)
        if let c = comparison, visibleCards.count >= 2 { speech.say(c.text + ".") }
    }

    // MARK: Delivery

    private func perform(_ actions: [Lifecycle.Action]) {
        for action in actions {
            switch action {
            case .accept(let id, let why): accept(id, why: why, automatic: true)
            case .decline(let id, let why): settle(id, .declined, "Declined: \(why)", automatic: true)
            case .expire(let id): settle(id, .expired, "Timer ran out", automatic: true)
            case .reached(let stage, let why): reached(stage, why: why, automatic: true)
            case .complete(let amount, let why): complete(pay: amount, why: why, automatic: true)
            case .ask(let q):
                question = q
                if preferences.nudges, let o = q == .accepted ? pendingOffer : trip { prompts.ask(q, offer: o) }
            }
        }
        if !actions.isEmpty { persist(); updateActivity() }
    }
    private func remember(_ text: String) {
        undo = (text, Store.State(journal: journal, preferences: preferences, lifecycle: lifecycle), Date().addingTimeInterval(20))
    }
    func performUndo() {
        guard let undo else { return }
        journal = undo.state.journal; lifecycle = undo.state.lifecycle
        self.undo = nil
        changed(); configureServices()
    }

    func accept(_ id: UUID, why: String = "Confirmed by you", automatic: Bool = false) {
        guard let i = journal.offers.firstIndex(where: { $0.id == id }), journal.offers[i].status != .completed else { return }
        guard trip == nil else { notice = "Finish the current trip before accepting another."; return }
        remember("Logged as accepted")
        let now = Date()
        if shift == nil { journal.shifts.append(Shift(start: now)) }
        journal.offers[i].status = .accepted
        journal.offers[i].milestones.accepted = now
        journal.offers[i].log("Accepted. \(why)", at: now, automatic: automatic)
        lifecycle.began(journal.offers[i], at: now)
        question = nil; prompts.clear()
        // Two live apps can send overlapping orders. One reminder, only when the other app has been active.
        let platform = journal.offers[i].platform
        let other = journal.offers.last { $0.platform != platform && $0.platform != .unknown && now.timeIntervalSince($0.date) < 7200 }?.platform
            ?? journal.alerts.last { $0.platform != platform && now.timeIntervalSince($0.at) < 7200 }?.platform
        if let other { notice = "Pause \(other.spoken) while you deliver."; if preferences.speak { speech.say("Accepted. Pause \(other.spoken).") } }
        changed(); configureServices(); replan()
    }
    func decline(_ id: UUID) { settle(id, .declined, "Declined. Confirmed by you", automatic: false); Haptics.tap() }
    private func settle(_ id: UUID, _ status: Offer.Status, _ why: String, automatic: Bool) {
        guard let i = journal.offers.firstIndex(where: { $0.id == id }), journal.offers[i].status == .seen else { return }
        journal.offers[i].status = status
        journal.offers[i].log(why, at: Date(), automatic: automatic)
        if lifecycle.pendingOffer == id { lifecycle.dismissed() }
        cards.removeAll { $0.id == id }
        question = nil; prompts.clear()
        changed()
    }

    func reached(_ stage: Stage, why: String = "Confirmed by you", automatic: Bool = false) {
        guard let i = journal.offers.lastIndex(where: { $0.isActive }) else { return }
        let now = Date()
        if !automatic { lifecycle.move(to: stage, at: now) }
        switch stage {
        case .atPickup:
            journal.offers[i].milestones.atPickup = journal.offers[i].milestones.atPickup ?? now
            learnPickup(i)
        case .toDropoff:
            let arrived = journal.offers[i].milestones.atPickup
            journal.offers[i].milestones.collected = journal.offers[i].milestones.collected ?? now
            if let arrived, journal.offers[i].waitMinutes == nil { journal.offers[i].waitMinutes = max(0, (now.timeIntervalSince(arrived) / 60 * 10).rounded() / 10) }
        case .atDropoff: journal.offers[i].milestones.atDropoff = now
        default: break
        }
        journal.offers[i].log(["atPickup": "Arrived at the restaurant", "toDropoff": "Order collected", "atDropoff": "At the customer"][stage.rawValue, default: stage.rawValue] + ". \(why)", at: now, automatic: automatic)
        if !automatic { Haptics.tap() }
        changed(); replan()
    }
    private func learnPickup(_ i: Int) {
        guard let me, let name = journal.offers[i].merchants.first else { return }
        let known = journal.offers[i].pickup
        // Several restaurants: only learn the one actually being stood at.
        guard journal.offers[i].merchants.count == 1 || known.map({ $0.km(to: me) < 0.15 }) ?? false, known.map({ $0.km(to: me) < 0.6 }) ?? true else { return }
        journal.learn(name, at: me)
        journal.offers[i].pickup = me
    }

    func complete(pay: Double? = nil, why: String = "Confirmed by you", automatic: Bool = false) {
        guard let i = journal.offers.lastIndex(where: { $0.isActive }) else { return }
        remember("Delivery logged")
        let now = Date()
        journal.offers[i].status = .completed
        journal.offers[i].finished = now
        if let start = journal.offers[i].milestones.accepted { journal.offers[i].actualMinutes = max(1, (now.timeIntervalSince(start) / 60).rounded()) }
        if let pay { journal.offers[i].pay = pay }
        if journal.offers[i].drops == 1, let me { journal.offers[i].dropoff = me.blurred; journal.offers[i].dropArea = gazetteer.suburb(at: me)?.name }
        journal.offers[i].log("Delivered, \(Format.money(journal.offers[i].pay))\(pay == nil ? " as offered" : ""). \(why)", at: now, automatic: automatic)
        lifecycle.finished(); question = nil; prompts.clear()
        Haptics.verdict(.good)
        changed(); configureServices(); replan()
    }
    func include(_ card: LiveCard) {
        remember("Add-on included")
        guard journal.extendTrip(with: card.offer, at: Date()), let trip else { undo = nil; return }
        lifecycle.extended(trip)
        cards.removeAll { $0.id == card.id }
        Haptics.tap(); changed(); replan()
    }
    func cancelTrip() {
        guard let i = journal.offers.lastIndex(where: { $0.isActive }) else { return }
        remember("Trip cancelled")
        journal.offers[i].status = .cancelled
        journal.offers[i].log("Cancelled by you", at: Date())
        lifecycle.finished(); question = nil
        changed(); configureServices()
    }
    func dismissQuestion() { question = nil; prompts.clear() }

    private func answered(_ id: UUID, _ action: String) {
        switch action {
        case "yes": accept(id, why: "Confirmed from the notification")
        case "no": decline(id)
        case "done": if trip?.id == id { complete(why: "Confirmed from the notification") }
        case "not": question = nil
        default: break
        }
        persist(now: true)
    }

    // MARK: Ledger

    func update(_ offer: Offer) {
        guard let i = journal.offers.firstIndex(where: { $0.id == offer.id }) else { return }
        let was = journal.offers[i]
        var next = offer
        next.log("Edited by you", at: Date())
        journal.offers[i] = next
        if was.isActive, !next.isActive { lifecycle.finished() }
        if !was.isActive, next.isActive { lifecycle.began(next, at: Date()) }
        changed(); configureServices()
    }
    func delete(_ offer: Offer) {
        remember("Entry deleted")
        journal.offers.removeAll { $0.id == offer.id }
        if lifecycle.tripOffer == offer.id { lifecycle.finished() }
        changed(); configureServices()
    }
    func add(_ offer: Offer, accepted: Bool) {
        var o = offer
        o.origin = me.map { Cell($0).centre }; o.area = me.flatMap { gazetteer.suburb(at: $0)?.name }
        o.log("Entered by you", at: Date())
        if !accepted { o.status = .declined }
        journal.offers.append(o)
        if accepted { accept(o.id) } else { changed() }
    }
    func save(_ pass: RidePass) {
        journal.passes.removeAll { $0.id == pass.id }
        journal.passes.append(pass)
        journal.passes.sort { $0.start < $1.start }
        journal.expenses.removeAll { pass.active($0.date) }
        changed()
    }
    func delete(_ pass: RidePass) { journal.passes.removeAll { $0.id == pass.id }; changed() }
    func save(_ spot: Spot) { journal.spots.removeAll { $0.id == spot.id || $0.name == spot.name }; journal.spots.append(spot); changed(); replan() }
    func delete(_ spot: Spot) { journal.spots.removeAll { $0.id == spot.id }; changed(); replan() }
    func setHome(_ p: Point?) {
        do { if !isDemo { try store.saveHome(p) }; home = p; if p == nil, preferences.mode == .home { preferences.mode = .maximise }; replan() }
        catch { notice = "The home pin could not be saved. Unlock your phone and try again." }
    }
    func restore(_ url: URL) {
        do { remember("Backup restored"); journal = try store.restore(from: url); lifecycle.finished(); changed(); replan(); notice = "Restored \(Format.plural(journal.offers.count, "offer"))." }
        catch { undo = nil; notice = "That file is not a DashIQ backup." }
    }
    func exportFiles() -> [URL] { (try? store.exportFiles(journal)) ?? [] }

    // MARK: Shortcuts

    /// Called by the user's notification automation. Returns whether the driver app should come forward.
    func alert(_ platform: Platform, title: String, body: String) -> Bool {
        let a = DriverAlert(at: Date(), platform: platform, title: title, body: body)
        journal.alerts.append(a)
        journal.tidy(Date())
        if a.kind == .offer || a.kind == .other { capture.expect(platform); lastOfferActivity = Date() }
        if a.kind == .offer, onShift, trip == nil, let me { journal.sightings.append(Sighting(time: a.at, point: Cell(me).centre, platform: platform)) }
        persist()
        return AlertAdvice.shouldOpenDriver(a, onShift: onShift && !isPaused, busy: trip != nil)
    }
    /// Come back only after an offer, while waiting. Never during a delivery, when the rider may be opening maps.
    var shouldReturn: Bool { onShift && !isPaused && trip == nil && lifecycle.pendingOffer == nil && Date().timeIntervalSince(lastOfferActivity) < 180 }
    /// The rider left a driver app. If an offer was on screen, it is gone now, so its outcome can be worked out straight away.
    func leftDriverApp() {
        guard !isDemo, capture.isLive, trip == nil else { return }
        perform(lifecycle.tick(Date().addingTimeInterval(31)))
    }

    func openDriver(_ platform: Platform) { DriverApps.open(platform) { self.showShortcutHelp = true } }

    // MARK: Clock and movement

    func phase(_ phase: ScenePhase) {
        switch phase {
        case .active:
            capture.setInFront(true)
            if !isDemo, !capture.isLive, journal.closeForgottenShift(Date()) { notice = "Your last shift was still running, so it was ended at your last activity."; changed() }
            configureServices()
            Task { if preferences.weather, !isDemo { await weather.refresh(me ?? preferences.base ?? .chatswood) } }
            replan()
        case .background:
            capture.setInFront(false)
            persist(now: true)
            store.flush()
        default: break
        }
        updateActivity()
    }

    private func configureServices() {
        guard !isDemo else { return }
        location.configure(on: preferences.smartLocation && (onShift || UIApplication.shared.applicationState == .active), precise: trip != nil, background: onShift && !isPaused)
        if !onShift { activity.end() }
    }

    private func moved(_ p: Point, _ speed: Double?) {
        perform(lifecycle.location(p, speed: speed, at: Date()))
        if planned.cell != Cell(p) { replan() }
        noteWaiting()
    }
    private func tick() {
        let now = Date()
        perform(lifecycle.tick(now))
        noteWaiting()
        if let undo, undo.until < now { self.undo = nil }
        cards.removeAll { c in c.gone.map { now.timeIntervalSince($0) > 600 } ?? false }
        if onShift, now.timeIntervalSince(planned.at) > 60 { replan() }
        if onShift, preferences.weather, !isDemo { Task { await weather.refresh(me ?? preferences.base ?? .chatswood) } }
        if onShift { updateActivity() }
    }
    /// Extends the current wait in small steps, so a crash or a killed app loses seconds rather than the shift.
    private func noteWaiting() {
        guard !isDemo, onShift, !isPaused, trip == nil, let me else { return }
        let now = Date(), spot = Cell(me).centre
        let watched = capture.isLive || journal.alerts.contains { now.timeIntervalSince($0.at) < 7 * 86400 }
        if let i = journal.waits.indices.last, journal.waits[i].point == spot, journal.waits[i].watched == watched, now.timeIntervalSince(journal.waits[i].end) < 1200, journal.waits[i].start >= (waitingSince ?? .distantPast).addingTimeInterval(-1) {
            guard now.timeIntervalSince(journal.waits[i].end) >= 4 else { return }
            journal.waits[i].end = now
        } else { journal.waits.append(Wait(point: spot, start: now, end: now.addingTimeInterval(1), watched: watched)) }
        persist()
    }

    // MARK: Planning

    /// Rebuilds the demand model, the advice and the map layer away from the main thread.
    func replan() {
        let now = Date(), j = journal, p = preferences, s = signals, at = me ?? preferences.base, h = home, a = analyst, layer = layer
        let name = placeName, idle = waitingSince.map { now.timeIntervalSince($0) / 60 } ?? 0
        planned = (now, at.map { Cell($0) })
        planning?.cancel()
        planning = Task {
            let plan = await Task.detached(priority: .utility) { () -> Plan in
                let lessons = Lessons(j, preferences: p, now: now)
                let demand = Demand(j, now: now, signals: s, gazetteer: a.gazetteer)
                var spots = j.spots.map { Place(name: $0.name, point: $0.point) }
                for c in a.gazetteer.clusters() where spots.allSatisfy({ $0.point.km(to: c.point) > 0.6 }) { spots.append(c) }
                var advice: Advice?
                var guide: [Point] = []
                if let at {
                    let left: Double? = p.finishBy.map { $0.timeIntervalSince(now) / 60 }
                    let homeward: Point? = p.mode == .home ? h : nil
                    advice = Positioning.advise(here: at, name: name, candidates: spots, demand: demand, router: a.router, payoffs: lessons.blended(p.target), speed: p.speed,
                                                costPerKM: p.costPerKM, minutesLeft: left, idle: idle, home: homeward, now: now)
                    if let to = advice?.place { guide = a.router.path(at, to.point) }
                }
                let here: OfferRate? = at.map { demand.rate(at: $0, on: now) }
                return Plan(lessons: lessons, demand: demand, spots: spots, advice: advice, here: here, heat: Self.heat(layer, j, demand, spots, now), guide: guide, worth: lessons.worth(target: p.target))
            }.value
            guard !Task.isCancelled else { return }
            lessons = plan.lessons; demand = plan.demand; spots = plan.spots; here = plan.here; heat = plan.heat; worth = plan.worth
            if advice?.headline != plan.advice?.headline { withAnimation(.snappy) { advice = plan.advice } } else { advice = plan.advice }
            guide = plan.guide
            updateActivity()
        }
    }

    struct Plan: Sendable {
        var lessons: Lessons; var demand: Demand; var spots: [Place]; var advice: Advice?; var here: OfferRate?; var heat: [HeatCell]; var guide: [Point]; var worth: Double
    }

    nonisolated private static func heat(_ layer: MapLayer, _ j: Journal, _ demand: Demand, _ spots: [Place], _ now: Date) -> [HeatCell] {
        switch layer {
        case .demand:
            var rows: [(Cell, OfferRate)] = demand.cells(on: now).map { ($0.cell, $0.rate) }
            for s in spots where !rows.contains(where: { $0.0 == Cell(s.point) }) { rows.append((Cell(s.point), demand.rate(at: s.point, on: now))) }
            let top = max(4, rows.map { $0.1.mean }.max() ?? 4)
            return rows.map { HeatCell(cell: $0.0, level: $0.1.mean / top, label: String(format: "%.1f/h", $0.1.mean), evidence: $0.1.evidence) }
        case .earnings:
            let recent = j.completed.filter { now.timeIntervalSince($0.date) < 84 * 86400 && $0.origin != nil }
            let rows: [(Cell, Double, Int)] = Dictionary(grouping: recent) { Cell($0.origin!) }.map { cell, list in
                let minutes = list.reduce(0.0) { $0 + $1.engaged }, net = list.reduce(0.0) { $0 + $1.net }
                return (cell, net * 60 / max(1, minutes), list.count)
            }
            let top = max(20, rows.map { $0.1 }.max() ?? 20)
            return rows.map { HeatCell(cell: $0.0, level: max(0, $0.1 / top), label: "\(Format.dollars($0.1))/h", evidence: $0.2 >= 5 ? .solid : .early) }
        case .offers:
            let recent = j.offers.filter { now.timeIntervalSince($0.date) < 14 * 86400 && $0.origin != nil }
            let rows: [(Cell, Int)] = Dictionary(grouping: recent) { Cell($0.origin!) }.map { ($0.key, $0.value.count) }
            let top = Double(max(3, rows.map { $0.1 }.max() ?? 3))
            return rows.map { HeatCell(cell: $0.0, level: Double($0.1) / top, label: "\($0.1)", evidence: .solid) }
        case .clear: return []
        }
    }

    // MARK: Saving

    private func changed() {
        lessons = Lessons(journal, preferences: preferences, now: Date())
        persist(); updateActivity()
    }
    private func persist(now: Bool = false) {
        guard !isDemo else { return }
        store.save(Store.State(journal: journal, preferences: preferences, lifecycle: lifecycle), now: now)
    }
    func retrySave() { persist(now: true) }
    private func saved(_ problem: String?) {
        if let problem {
            if saveProblem == nil, preferences.speak { speech.say("DashIQ could not save. Your latest changes are not stored yet.") }
            saveProblem = problem
        } else if saveProblem != nil { saveProblem = nil; notice = "Saving works again." }
    }

    private func updateActivity() {
        publishSnapshot()
        guard let shift, !isDemo else { return }
        typealias S = ShiftAttributes.ContentState
        let total = shiftSummary, earned = Format.money(total?.gross ?? 0)
        let state: S
        if isPaused {
            state = S(phase: .paused, tone: .calm, symbol: "pause.fill", headline: "On a break", detail: "Tap to resume", figure: "Break", earned: earned, since: shift.pausedSince ?? shift.start)
        } else if let trip {
            let steps: [Stage: (String, String)] = [.toPickup: ("To pickup", "bicycle"), .atPickup: ("At restaurant", "bag.fill"), .toDropoff: ("To customer", "bicycle"), .atDropoff: ("At customer", "door.left.hand.open")]
            let step = steps[lifecycle.stage] ?? ("Delivering", "bicycle")
            state = S(phase: .trip, tone: .calm, symbol: step.1, headline: trip.title, detail: "\(step.0) · Tap to return", figure: Format.money(trip.offered), earned: earned, since: trip.milestones.accepted ?? trip.date)
        } else if let card = visibleCards.last, let a = card.picture?.assessment {
            state = S(phase: .offer, tone: a.verdict >= .good ? .good : a.verdict == .close ? .fair : .bad, symbol: a.verdict >= .good ? "hand.thumbsup.fill" : a.verdict == .close ? "equal.circle.fill" : "hand.thumbsdown.fill",
                      headline: a.verdict.title, detail: "\(card.offer.merchants.first ?? Format.money(card.offer.pay)) · \(Format.money(card.offer.pay)) · \(Format.km(card.offer.km))", figure: "\(Format.dollars(a.hourly.mid))/h", earned: earned,
                      since: card.offer.firstSeen, until: card.offer.expires.flatMap { $0 > Date() ? $0 : nil })
        } else if question == .accepted, let o = pendingOffer {
            state = S(phase: .question, tone: .fair, symbol: "questionmark", headline: "Did you accept?", detail: "\(Format.money(o.offered)) · \(o.title)", figure: "?", earned: earned, since: o.date)
        } else {
            state = S(phase: .waiting, tone: advice?.kind == .move ? .fair : .calm, symbol: advice?.kind == .move ? "arrow.up.right" : "bicycle", headline: advice?.headline ?? "Waiting for offers",
                      detail: advice?.kind == .move ? advice!.detail : here.map { "\(Int($0.chance(within: 10) * 100))% chance of an offer in 10 min" } ?? "", figure: total?.perHour.map { "\(Format.dollars($0))/h" } ?? "Live", earned: earned, since: waitingSince ?? shift.start)
        }
        activity.update(state, started: shift.start, enabled: preferences.liveActivity)
    }

    /// Writes the small widget snapshot. Missing App Group sharing is ignored so an unsigned install still runs.
    private func publishSnapshot() {
        guard !isDemo else { return }
        let earned = Format.money(shiftSummary?.gross ?? 0)
        let snap: OfferSnapshot
        if !onShift {
            snap = .offShift
        } else if isPaused {
            snap = OfferSnapshot(updated: Date(), onShift: true, paused: true, phase: "paused", headline: "On a break", detail: "Tap to resume", figure: "Break", merchant: nil, pay: nil, verdict: nil, hourly: nil, stage: nil, earned: earned, shared: true)
        } else if let trip {
            let stages: [Stage: String] = [.toPickup: "To pickup", .atPickup: "At restaurant", .toDropoff: "To customer", .atDropoff: "At customer"]
            let stage = stages[lifecycle.stage] ?? "Delivering"
            snap = OfferSnapshot(updated: Date(), onShift: true, paused: false, phase: "trip", headline: trip.title, detail: stage, figure: Format.money(trip.offered), merchant: trip.merchants.first, pay: Format.money(trip.offered), verdict: nil, hourly: nil, stage: stage, earned: earned, shared: true)
        } else if let card = visibleCards.last, let a = card.picture?.assessment {
            snap = OfferSnapshot(updated: Date(), onShift: true, paused: false, phase: "offer", headline: a.verdict.title, detail: card.offer.merchants.first ?? Format.km(card.offer.km), figure: "\(Format.dollars(a.hourly.mid))/h", merchant: card.offer.merchants.first, pay: Format.money(card.offer.pay), verdict: a.verdict.title, hourly: "\(Format.dollars(a.hourly.mid))/h", stage: nil, earned: earned, shared: true)
        } else if question == .accepted, let o = pendingOffer {
            snap = OfferSnapshot(updated: Date(), onShift: true, paused: false, phase: "question", headline: "Did you accept?", detail: o.title, figure: "?", merchant: o.merchants.first, pay: Format.money(o.offered), verdict: nil, hourly: nil, stage: nil, earned: earned, shared: true)
        } else {
            snap = OfferSnapshot(updated: Date(), onShift: true, paused: false, phase: "waiting", headline: advice?.headline ?? "Waiting for offers", detail: "On shift", figure: shiftSummary?.perHour.map { "\(Format.dollars($0))/h" } ?? "Live", merchant: nil, pay: nil, verdict: nil, hourly: shiftSummary?.perHour.map { "\(Format.dollars($0))/h" }, stage: nil, earned: earned, shared: true)
        }
        OfferSnapshotStore.save(snap)
    }

    // MARK: Samples

    #if DEBUG || targetEnvironment(simulator)
    func load(_ sample: Sample) {
        isDemo = true
        store = Store(ephemeral: true)
        journal = sample.journal; preferences = sample.preferences; lifecycle = sample.lifecycle; home = sample.home
        cards = []; signals = []; notice = nil; question = sample.question
        location.pretend(sample.me)
        if let sky = sample.sky { weather.show(sky) }
        lessons = Lessons(journal, preferences: preferences, now: Date())
        for (live, scene) in sample.live { cards.append(LiveCard(offer: live)); scenes[live.id] = scene.map { ($0, 2.17, []) }; analyse(live, announce: false) }
        replan()
    }
    #endif
}
