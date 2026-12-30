# Architecture

```
 driver app on screen          GPS            driver notification
        |                       |                     |
  CaptureService          LocationService      Shortcuts intent
  frame -> cue -> OCR           |                     |
        |                       v                     v
  OfferReader -> OfferTracker -> AppModel <--- AlertAdvice
                                  |   ^
              Analyst: places, destination, decision
                                  |   |
                    Lifecycle (accept? arrived? done?)
                                  |
             Journal file, speech, map, Live Activity
```

`DashCore` is pure and deterministic: it takes data and a date and returns data. `AppModel` is the only place state changes. Heavy work (routing, demand, decisions) runs in detached tasks on immutable copies.

## Reading the screen

1. **Cue.** Each frame is shrunk to 196 px wide. `SceneCue` looks for a wide orange-red or green button. This costs almost nothing.
2. **Schedule.** `SamplingPolicy` decides whether to run OCR. A still driver-app screen is observed about once a second. Movement, a new button, a waiting notification or an undecided offer ramp that up. Heat and Low Power Mode stretch every gap; critical heat pauses OCR. Frames that arrive while a read is in flight are dropped.
3. **Locate the card.** `OfferReader` finds the action button, then the largest amount above it. Text above that is the map and is excluded from the offer, so street names cannot become restaurants.
4. **Interpret.** Regular expressions run only on the card's rows. Stops, orders, pickups and drops are separate fields. `StopCounts` derives drops from stops minus pickups and says whether that is certain.
5. **Vote.** `OfferTracker` weighs every field over frames. One crisp frame with a visible button is enough. A changed restaurant spelling never resets the count. The same card seen again within two minutes is the same offer.
6. **Second look.** iOS sends no new frames for a still screen, so an undecided frame is re-read once at higher zoom. The first-pass map grid is kept for that same frame so a late confirmation still has pins. OCR failure is reported separately from "no offer", with only an error domain and code.

Frames are ignored while DashIQ is in front, because its own cards look like offers. The capture stream keeps running in the background so an offer on Dasher is still read. Coming back to DashIQ pauses OCR and keeps the current offer.

Platform detection adds up clues (wording, button colour, "stops", Red Card, notification source). Below a clear margin it stays unknown.

## Where an offer ends

`DestinationModel` returns a `DropBelief`: weighted candidate points, a method and a radius.

- **Pins.** The driver app's map is north-up with an unknown scale and offset. The rider's position and the restaurant's address fix both (`MapSolver`, weighted least squares). Remaining pins are customers. The answer must agree with the advertised distance.
- **Suburb.** A printed drop suburb.
- **Ring.** Every street at the right remaining riding distance from the restaurant. Shown as faint dots.

## Streets and hills

`graph.bin` (about 1 MB) holds 26,000 junctions from OpenStreetMap. Each edge stores flat-equivalent length in both directions, computed from LiDAR gradients every 20 m for a heavy 250 W bike. Dijkstra over the whole graph takes roughly 10 ms, so every offer gets real cycling times offline. Outside the map, `Leg.direct` is used and marked `estimated`.

## Is it worth taking

`Reservation.solve` finds the hourly income the best acceptance policy would earn, from the offers actually received and how often they arrive. An offer is worth taking when its net pay beats that rate for the time it uses. That single rule already prices idle time.

- Advertised and modelled time are averaged in log space, weighted by reliability. They are never added.
- Time used includes the unpaid ride back and the expected wait at the destination compared with here.
- Heading home measures time until home, minus the ride home that was needed anyway.
- Hourly figures carry a range. Two offers are compared by dollars above waiting, with a "too close to call" band.

## Where to wait

`Demand` is a Gamma-Poisson model of offers per waiting hour. Quiet minutes count as evidence. Weights fall with distance, time of day, weekday and age. With little data it returns a labelled pattern. `Positioning` recommends moving only if the gain clears a threshold and the uncertainty.

## Knowing what happened

`Lifecycle` combines screen stages, GPS and timing. Strong agreement logs automatically, with the reason in the entry's trail and a 20-second undo. Weak evidence becomes one question. GPS alone never accepts or completes.

## Storage

`Application Support/DashIQ/journal.json`, `preferences.json`, `lifecycle.json`, written atomically, with `journal.previous.json` as a rolling fallback. Version 0.3 data in UserDefaults (`dashiq.v3`) is imported once and left in place. Home is in `ride-base.json`, complete protection, excluded from backup and export. Customer positions are stored to about 250 m, waiting positions to a 450 m square.

## Decisions worth knowing

| Decision | Why |
| --- | --- |
| No Foundation Models | Unsupported on the base iPhone 15. |
| No trained Core ML model yet | No labelled screenshots exist. Layout rules and colour are stronger until they do. |
| Offline graph instead of `MKDirections` | Instant, private, hill-aware, not rate limited. |
| JSON file instead of SwiftData | A few MB at most, trivially portable, testable on Linux. |
| Open-Meteo, then MET Norway | Both free and keyless. Open-Meteo adds humidity, gusts, feels-like and UV. |
| Two IPAs | If a signing tool ever rejects the extension, the Lite build still installs. |
