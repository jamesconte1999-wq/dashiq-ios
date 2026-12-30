# DashIQ: guide for agents

Personal iOS 27 app for one delivery rider on a Lime share e-bike in Sydney. Installed as an unsigned IPA through iLoader on Windows. There is no Mac, no App Store build and no server.

Read `ARCHITECTURE.md` for how it works, `ROADMAP.md` for what is next, `TESTING.md` before claiming something works.

## Rules that must not be broken

- Bundle identifier stays `com.dashiq.native.personal`. Changing it orphans the owner's data.
- Stored data must stay readable. `Journal` decoding is lenient and additive: add optional fields, never rename or repurpose one. Keep `Migration` and its Build 15 fixture test.
- **This repository is public.** Never commit the owner's home suburb, home pin, real screenshots with customer details, or credentials.
- No paid or keyed APIs. No analytics. Screen frames and customer details never leave the phone and are never written to disk.
- Never automate accept or decline. Never log an uncertain acceptance or completion: ask instead (`Lifecycle.swift`).
- Bicycle routing only. AUD, kilometres, Celsius, `Australia/Sydney` (`Demand.sydney`).
- Label where every estimate comes from. Pattern, personal history and platform data are three different things.
- The phone is a base iPhone 15. Apple Intelligence and Foundation Models do not run on it.

## Layout

| Path | Contents |
| --- | --- |
| `Packages/DashCore/Sources/DashCore` | All logic. Pure Swift and Foundation. Runs on Linux. |
| `Packages/DashCore/Sources/DashVision` | Apple Vision and pixel-buffer adapter. |
| `App` | SwiftUI and iOS services. `AppModel` owns state. |
| `Widgets`, `Shared` | Live Activity, Control Centre button, Home and Lock Screen widgets, types shared with the app. |
| `tools` | Map data builder, fixture drawing, IPA packaging, simulator screenshots. |

If a rule can be tested without a phone, it belongs in `DashCore`.

## Commands

```bash
swift test --package-path Packages/DashCore     # on Linux or macOS; the app itself only compiles in CI
python3 tools/build_geodata.py                  # rebuild streets, hills, merchants, suburbs
python3 tools/make_fixtures.py                  # redraw offer card fixtures
```

Pushing to `main` or `cursor/**` runs four jobs: core tests, IPA, Apple Vision tests, simulator screenshots. Look at the `screens` artifact after any interface change.

## Releasing

Raise `CURRENT_PROJECT_VERSION` in `project.yml` for every installable build, and add a `CHANGELOG.md` entry. Merging to `main` is the owner's decision.
