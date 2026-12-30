# Testing

## What is proven where

| Level | Proves | Does not prove |
| --- | --- | --- |
| `DashCoreTests` (Linux) | Parsing, voting, routing, decisions, demand, lifecycle, migration, minimum earnings | Anything about iOS |
| `DashVisionTests` (macOS) | Apple's OCR reads the fixture cards; pins solve to the true drop | That real driver apps look like the fixtures |
| `ipa` job | It compiles; identifiers, permissions and map data are present | That it installs or runs |
| `screens` job | Screens render with sample data | Screen capture, speech, background work |
| Your iPhone | Everything else | |

The fixture cards are **reconstructions from descriptions**, not screenshots. Uber wording comes from Fair Work Commission exhibit AH-7 (MS2024/3). Delivery-stage phrases come from help pages and guides and are unconfirmed on an Australian device.

## Device checklist

Install over the existing app with the same Apple Account. Then check, in order:

1. **History.** Ledger shows your earlier trips. Home pin is still set.
2. **Start shift.** Choose the whole screen in the iOS prompt. The dot by the timer turns green.
3. **Offer.** Open a saved DoorDash screenshot in Photos. Within two seconds you should hear one verdict. Swipe away and back: it must not repeat.
4. **Return.** Tap the Dynamic Island. DashIQ opens with the offer card.
5. **Background.** Leave Dasher open for 15 minutes. The timer, location and reading should continue.
6. **Real delivery.** Note where the automatic steps were right, wrong or silent. The Ledger entry lists each one with its reason.
7. **Heat and battery.** Note battery use over an hour.
8. **Control Centre.** Add Return to DashIQ. Tap it from Control Centre and from the Lock Screen control slot. DashIQ should open on Live, with the current offer if one is showing.
9. **Lock Screen.** Add the DashIQ circular and rectangular widgets. One tap should open DashIQ. During a shift the Live Activity should still show the offer or trip.
10. **Focus.** Allow DashIQ, or add the DashIQ Focus filter. Return to DashIQ should still open the live cockpit.
11. **Dynamic Island during a delivery.** Accept a trip, leave DashIQ, and confirm the island stays up with merchant, pay and stage (to pickup, at restaurant, to customer, at customer). Tap it to return. DashIQ must not yank you back by itself while you are delivering.
12. **Home widget.** Add the small and medium DashIQ widgets. One tap returns to DashIQ. If the widget shows DashIQ / Tap to return instead of the live offer, iLoader did not share the App Group; the Live Activity is then the live view.

If an offer is misread, take a screenshot and use Check an offer by hand. If that is also wrong, the screenshot is what a future fix needs. Cover customer details first.

## Adding a real screenshot as a test

Redact it, add the PNG to `Packages/DashCore/Tests/DashVisionTests/Fixtures`, and add an entry to `cards.json` with the true values. Pushing runs it through Apple's OCR.
