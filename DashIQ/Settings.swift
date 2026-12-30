import SwiftUI
import Photos

extension Dashboard {
    var settings: some View {
        NavigationStack {
            Form {
                Section("Dashboard") {
                    layoutPicker
                    Text("Focus shows the newest offer first. Compare shows up to four recent scans. Shift puts earnings and your daily goal first.").font(.footnote)
                }
                Section("Shift map") {
                    Text("Start a shift to count idle time in the selected area. Pause idle for breaks and end your shift when offline. Accepting a trip in DashIQ stops the timer until completion. Locate centres the map only. Switch areas manually when you move.").font(.footnote)
                    Text("Choose a pin to compare platforms. Rates use logged offers per waiting hour in matching weekday and two-hour windows from the last 12 weeks. Nearby suggestions compare the next 30 minutes after approximate travel.").font(.footnote)
                }
                Section("Optional shortcut") {
                    Text("Create DashIQ Scan in Apple Shortcuts: Take Screenshot → Extract Text from Image (Screenshot) → URL Encode (Text from Image) → Text (dashiq://offer?text= followed by URL Encoded Text) → Open URLs (Text). Assign to AssistiveTouch. This opens native DashIQ and analyses immediately, even without a shift or Photos access. Check the result before deciding in Dasher.").font(.footnote)
                }
                Section("Photo fallback") {
                    Toggle("Scan on return during shifts",isOn:$autoRead)
                        .onChange(of:autoRead) { _, on in
                            if on { Task {
                                let state = await PHPhotoLibrary.requestAuthorization(for:.readWrite)
                                if state != .authorized && state != .limited { autoRead = false }
                            } }
                        }
                    Toggle("Speak verdicts",isOn:$voice)
                    Text("While a shift is running, returning to Home, Analyse or Insights can read a new accessible screenshot from the last 90 seconds. Clear the current offer first. Any screenshot may be read. Full access finds new images automatically. The photo picker works without it.").font(.footnote).foregroundStyle(.secondary)
                }
                Section("Back to Dasher") {
                    Toggle("Show shortcut button",isOn:$legacyReturn)
                    Text("In Apple Shortcuts, create Back to Dasher with one Open App action set to the Dasher driver app. Test it once. The red button on Home and Analyse runs it without logging a decision. A new scan can replace the previous unlogged scan after you return.").font(.footnote)
                }
                Section("Profile") {
                    Picker("Vehicle",selection:$vehicle) { Text("E-bike").tag("E-bike"); Text("Car").tag("Car") }.pickerStyle(.segmented)
                    LabeledContent("Area") { TextField("Area",text:$area).multilineTextAlignment(.trailing) }
                    Stepper("Daily gross · \(money(dailyGoal))",value:$dailyGoal,in:10...5000,step:10)
                    Stepper("Trip net / hr · \(money(target))",value:$target,in:1...300)
                    Stepper("Min / km · \(money(minimumPayPerKM))",value:$minimumPayPerKM,in:0...20,step:0.25)
                    Stepper("Reserve · \(Int(reserve))%",value:$reserve,in:0...100,step:1)
                }
                Section("Travel estimates") {
                    if bike {
                        Stepper("Speed · \(fmt(bikeSpeed)) km/h",value:$bikeSpeed,in:5...40)
                        Stepper("Cost / km · \(money(costBike))",value:$costBike,in:0...5,step:0.01)
                        Button("Manage Lime pass") { passSheet = true }
                        Stepper("Other shift fee · \(money(passCost))",value:$passCost,in:0...200,step:0.5).disabled(book.start != nil)
                        Text("Leave at $0 for Lime. This fee is charged at shift start only when no tracked pass is active.").font(.caption)
                    } else {
                        Stepper("Speed · \(fmt(carSpeed)) km/h",value:$carSpeed,in:5...100)
                        Stepper("Cost / km · \(money(costCar))",value:$costCar,in:0...5,step:0.01)
                    }
                    Stepper("Pickup wait · \(fmt(pickupWait)) min",value:$pickupWait,in:0...60)
                    Stepper("Extra distance · \(Int((extraDistance*100).rounded()))%",value:$extraDistance,in:0...2,step:0.05)
                    Text("After 3 recorded waits at the same restaurant and area, auto time uses the most recent 10 waits there.").font(.caption)
                }
                Section("Milestones") {
                    Stepper("Prior drops · \(priorDeliveries)",value:$priorDeliveries,in:0...100000)
                    Stepper("Promo goal · \(promo)",value:$promo,in:0...500)
                    Button("Count promo from now") { promoStart = Date().timeIntervalSince1970 }
                    Text(promoStart == 0 ? "Currently counting all logged completions." : "Counting since " + Date(timeIntervalSince1970:promoStart).formatted()).font(.footnote)
                }
                Section("DashIQ 0.3 · Build 11") {
                    Text("Independent of DoorDash, Uber and Lime. All figures are estimates. Records and screenshot identifiers stay on this device. No screen images or full OCR transcripts are saved. Logged trips include the pickup names you keep.").font(.footnote)
                }
            }.navigationTitle("Settings").tint(lime)
        }
    }
}
struct Finish: View {
    @Environment(\.dismiss) var dismiss
    let offer: Offer
    var save: (Offer) -> Void
    @State private var pay:String
    @State private var minutes:String
    @State private var wait:String
    @State private var restaurant:String
    @State private var area:String
    @State private var count:Int
    @State private var orders:Int
    @State private var pickups:Int
    @State private var service:Platform
    init(offer:Offer,save:@escaping (Offer)->Void) {
        self.offer = offer; self.save = save
        let elapsed = max(1,Int(-offer.date.timeIntervalSinceNow/60))
        _pay = State(initialValue:String(offer.pay))
        _minutes = State(initialValue:offer.completed ? (offer.actual.map { String($0) } ?? "") : String(elapsed))
        _wait = State(initialValue:offer.wait.map { String($0) } ?? "")
        _restaurant = State(initialValue:offer.venue ?? "")
        _area = State(initialValue:offer.area ?? "")
        _count = State(initialValue:offer.drops)
        _orders = State(initialValue:offer.orderCount ?? 0)
        _pickups = State(initialValue:offer.pickupCount ?? 0)
        _service = State(initialValue:offer.service)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Confirm totals") {
                    field("Total pay ($)",$pay)
                    field("Actual minutes",$minutes)
                    field("Wait minutes",$wait)
                    Stepper("Deliveries · \(count)",value:$count,in:1...9)
                    Text("Estimated \(fmt(offer.minutes)) min. Check elapsed time before saving. Leave wait blank if unknown.").font(.footnote)
                }
                Section("Learn from this trip") {
                    Picker("Platform",selection:$service) {
                        ForEach(Platform.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }
                    TextField("Pickup names",text:$restaurant,axis:.vertical)
                    Stepper("Orders · \(orders == 0 ? "Unknown" : String(orders))",value:$orders,in:0...9)
                    Stepper("Pickups · \(pickups == 0 ? "Unknown" : String(pickups))",value:$pickups,in:0...9)
                    TextField("Area",text:$area)
                }
            }.navigationTitle(offer.completed ? "Edit trip" : "Complete trip")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("Save") {
                        var v = offer
                        v.pay = number(pay); v.actual = minutes.isEmpty ? nil : number(minutes)
                        v.wait = wait.isEmpty ? nil : number(wait)
                        v.venue = restaurant.trimmingCharacters(in:.whitespacesAndNewlines)
                        v.area = area; v.count = count; v.platform = service
                        v.orderCount = orders > 0 ? orders : nil
                        v.pickupCount = pickups > 0 ? pickups : nil
                        if !v.completed { v.finished = Date() }
                        v.completed = true; save(v); dismiss()
                    }.disabled(!valid)
                }
            }
        }
    }
    var valid:Bool {
        let m = minutes.isEmpty ? offer.minutes : number(minutes)
        let w = Double(wait.replacingOccurrences(of:",",with:"."))
        return number(pay) > 0 && m >= 1 && m <= 1440 && (wait.isEmpty || (w ?? -1) >= 0 && (w ?? 99999) <= m)
    }
}
func field(_ title:String,_ value:Binding<String>) -> some View {
    LabeledContent(title) { TextField("—",text:value).keyboardType(.decimalPad).multilineTextAlignment(.trailing).accessibilityLabel(title) }
}
struct PassForm:View {
    @Environment(\.dismiss) var dismiss
    let existing:[Pass]
    var save:(Pass)->Void
    @State private var pass:Pass
    @State private var price:String
    @State private var allowance:String
    @State private var used:String
    init(existing:[Pass],save:@escaping (Pass)->Void) {
        self.existing = existing; self.save = save
        let v = existing.first(where:{ $0.active(Date()) }) ?? Pass(start:Date(),price:0,allowance:0,used:0,hours:72)
        _pass = State(initialValue:v)
        _price = State(initialValue:v.price > 0 ? String(v.price) : "")
        _allowance = State(initialValue:v.allowance > 0 ? String(v.allowance) : "")
        _used = State(initialValue:String(v.used))
    }
    var overlap:Bool { existing.contains { $0.id != pass.id && $0.start < pass.end && $0.end > pass.start } }
    var valid:Bool {
        guard let a = Int(allowance), let u = Int(used) else { return false }
        return number(price) > 0 && a > 0 && a <= 100000 && u >= 0 && u <= a && !overlap
    }
    var body:some View {
        NavigationStack {
            Form {
                Section("Enter the details from Lime") {
                    DatePicker("Activated",selection:$pass.start,in:...Date())
                    Stepper("Duration · \(pass.hours) hours",value:$pass.hours,in:1...720)
                    field("Price ($)",$price)
                    field("Included minutes",$allowance)
                    field("Used minutes",$used)
                    Text("Expires " + pass.end.formatted()).foregroundStyle(.secondary)
                    if overlap { Text("Dates overlap another saved pass.").foregroundStyle(cautionTone) }
                }
                Text("This tracker is manual. The price counts once on activation and replaces any e-bike shift fees within the pass period.").font(.footnote)
            }.navigationTitle("Lime pass").toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("Save") {
                        pass.price = number(price); pass.allowance = Int(allowance) ?? 0; pass.used = Int(used) ?? 0
                        save(pass); dismiss()
                    }.disabled(!valid)
                }
            }
        }
    }
}
