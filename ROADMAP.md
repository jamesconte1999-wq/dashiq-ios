# Roadmap

Ordered by expected value. Each stage should be installable by itself.

## 1.1 Confirm on the phone
Needs a few real shifts on 1.0.
- Correct stage phrases using real Dasher screens.
- Tune the reader with redacted screenshots of real offers.
- Confirm the Shortcuts notification filter from collected Dasher title and message wording. The in-app DoorDash offer filter is already in place; the Shortcuts paste string is not confirmed. Setup can keep an opt-in diagnostics log for that collection.
- Measure battery and heat, then adjust `SamplingPolicy`.
- Check whether DoorDash's distance includes the ride to the restaurant. `DestinationModel.ring` assumes it does.

## 1.2 Learn from real rides
- Learn actual riding speed from completed legs, separately for hills and rain.
- Score past advice: did moving pay off? Show the hit rate.
- Learn how long after closing time each restaurant stays slow.
- Turn the pin solver's errors into better radius estimates.

## 1.3 Uber
Needs an approved account and real screens.
- Real card and stage fixtures. Trip Radar lists with several offers.
- Prompt to go offline on the second app, and back online afterwards.

## Later
- Small on-device classifier for screen type, once a few hundred labelled frames exist.
- Swap-bike advice when a Lime battery is low, if its level can be read from the Lime app screen.
- Apple Watch haptics for verdicts, if signing allows it.
- Weekly review with one suggested change for the week ahead.

## Considered and rejected
- Automatic accept or decline: against the owner's wishes and platform rules.
- Foundation Models: unavailable on this iPhone.
- Live traffic or platform demand feeds: none exist that are free and genuine.
