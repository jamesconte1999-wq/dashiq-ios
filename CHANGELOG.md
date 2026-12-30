# Changelog

## Unreleased

- Capture now watches a still driver-app screen about once a second and only ramps OCR when the screen changes or an offer needs a closer look.
- Heat and Low Power Mode stretch those gaps. Critical heat stops OCR until the phone cools.
- Leaving DashIQ for Dasher keeps screen reading and the current offer. A short background task finishes an in-flight read and save if iOS is about to suspend.
- At most one frame is held for a second look. Extra frames are dropped instead of queued.
- OCR failure is reported as a privacy-safe domain and code, not as "No offer on screen".
- An offer confirmed on the second look keeps the first-pass map scene from that same held frame.

## 1.0.0 (16), 30 December 2026

Rebuilt from the ground up. Existing history, passes, settings and home pin are imported.

**Reading offers**
- Reads the four reported DoorDash layouts, including `1 hr 14 min`, `4 stops`, wrapped restaurant names and Shop & Deliver counts.
- Works on a still screenshot. Earlier builds needed two frames, and a still screen only sends one.
- Map labels can no longer corrupt a reading. A misread letter no longer resets it.
- Recognises DoorDash without its name on screen. Uber support uses wording from Australian tribunal exhibits.
- Works out the likely drop area from the pins on the map.

**Deciding**
- Compares each offer with what the same time would earn by waiting, learned from your own offers.
- Real cycling times with hills, offline, for every offer.
- Counts the unpaid ride back, slow restaurants, shopping time and where the trip leaves you.
- Heading home, Stay local, Easy ride and Daily goal modes, plus a finish time.

**Interface**
- Full-screen live map with one card that shows what matters now.
- Dynamic Island and Lock Screen. Tap to return from a driver app.
- Dark and Sunlight themes.

**Automation**
- Accepts, arrivals and completions are logged from evidence, with undo. DashIQ asks when unsure.
- Shortcuts actions that open Dasher only for real alerts on shift, and bring DashIQ back afterwards.
- Collects real notification wording so the exact filter can be chosen.

**Other**
- Weather names your suburb and shows rain, humidity, gusts and warnings.
- Weekly minimum-earnings floor under the 2026 Fair Work order, shown separately from income.
- Backup, restore and spreadsheet export.

**Removed**
- Focus, Compare and Shift layouts, the AssistiveTouch setup and scanning Photos on return. Manual screenshot checking remains, and the old `dashiq://offer` link still works.

## 0.3.0 (15) and earlier

See Git history. The last 0.3 build is commit `708cb66`.
