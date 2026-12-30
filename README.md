# DashIQ

A delivery companion for one rider, one iPhone and a share e-bike in Sydney. It reads offers on screen, says whether they are worth taking, and learns where waiting pays.

Everything runs on the phone. No account, no subscription, no server. Not affiliated with DoorDash, Uber or Lime.

Requires iOS 27.

## Install from Windows

1. Open the latest successful **Build DashIQ iOS** run under Actions.
2. Download **DashIQ-iOS** and unzip it.
3. Install `DashIQ.ipa` with [iLoader](https://iloader.app/), using the same Apple Account as before. Install over the existing app to keep your data. Do not delete the app first.
4. If signing fails because of an extension, use `DashIQ-Lite.ipa`. It lacks only the Dynamic Island and Control Centre button.

Free signing lasts seven days. Refresh it from iLoader before then.

## First shift

1. Open DashIQ and check **Ledger** for your earlier trips.
2. Tap **Start shift**. In the iOS prompt, choose your whole screen.
3. Follow **Setup → Automatic app switching** once, to improve your existing Dasher automation.
4. Tap the Dynamic Island, Control Centre button, or DashIQ widget whenever you want DashIQ back.
5. Optional: add the DashIQ Home Screen or Lock Screen widget. If it only says Tap to return, iLoader could not share live offer data; the Dynamic Island still shows the offer.

Use it only while stopped. Accept and decline in the driver app; DashIQ never does that for you.

## For developers

`AGENTS.md` has the rules and commands, `ARCHITECTURE.md` the design, `TESTING.md` what is and is not proven.

Streets, restaurants and suburbs © OpenStreetMap contributors, [ODbL](https://www.openstreetmap.org/copyright). Terrain © Commonwealth of Australia (Geoscience Australia), CC BY 4.0. Weather from Open-Meteo and MET Norway, CC BY 4.0.
