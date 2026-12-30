# DashIQ Native • 0.3.0
Personal offline SwiftUI delivery companion for iPhone (iOS 17+). Independent, not affiliated with DoorDash. No paid APIs or hosting.

## Build
Actions > Build DashIQ iOS > Run workflow. Download the DashIQ-iOS artifact, unzip to get the unsigned DashIQ.ipa. On Windows, open official iLoader (https://iloader.app/), connect and trust your unlocked iPhone, sign in with your signing Apple Account, and import DashIQ.ipa. Follow on-device developer trust and Developer Mode prompts. SideStore and WireGuard are optional. Sign locally; never upload Apple credentials or pairing files. Refresh/reinstall before seven-day expiry with the same signing account.

## Use
Start a shift. While safely stopped, take a screenshot, open Analyse and choose Latest screenshot or Choose screenshot. Verify payout, distance and estimated time before logging. Mark accepted offers completed in Activity. Settings allow configurable car/e-bike costs, allocated pass costs, target net rate and prior delivery count. Estimated earnings are not DoorDash account data, and Fast Pay count is not eligibility verification. No raw screenshots or OCR text are stored. v0.2 adds a one-tap latest-screenshot entry, daily goal and hourly chart, three-level verdict, adjustable speed/wait/extra-distance model, minimum payout per kilometre and maximum profitable time. No overlay or Live Activities yet. Device testing required.

## Quick Scan (v0.3 experimental)
After installing and opening DashIQ at least once, create a shortcut in Apple's Shortcuts app:
1. Take Screenshot.
2. Analyse DashIQ Offer — set Screenshot to the output of Take Screenshot (if needed, insert Convert Image to PNG).
3. Speak Text — set text to the output from Analyse DashIQ Offer.
4. Name it DashIQ Quick Scan. In Settings > Accessibility > Touch > AssistiveTouch > Custom Actions, assign it to Double-Tap if listed; otherwise run from Siri or a supported Shortcuts control. Test while stationary.
The action is designed to run without foregrounding DashIQ; actual capture and behavior must be verified on device. It requires plausible offer text and unique payout/distance, and estimates duration using your app settings. It does not log, save or transmit screenshots or accept/decline orders. If recognition fails, open the app and manually verify. Free signing behavior for App Intents needs device testing.
