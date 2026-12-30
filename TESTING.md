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
7. **Notifications.** Leave the Shortcuts filter empty. After a few real Dasher alerts appear under Setup → Automatic app switching, confirm the title and message before pasting a filter. For the field test, Setup → Notification diagnostics can be turned on to keep a local log of title, body, classification, capture and recognition. Clear it afterwards.
8. **Heat and battery.** Note battery use over an hour.

If an offer is misread, take a screenshot and use Check an offer by hand. If that is also wrong, the screenshot is what a future fix needs. Cover customer details first.

## Adding a real screenshot as a test

Redact it, add the PNG to `Packages/DashCore/Tests/DashVisionTests/Fixtures`, and add an entry to `cards.json` with the true values. Pushing runs it through Apple's OCR.
