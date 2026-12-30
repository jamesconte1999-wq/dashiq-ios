# DashIQ · 0.3.0
![Focus, Compare and Shift dashboard design concepts](DashIQ-Options.png)

Independent local delivery journal for iPhone, iOS 17 or later. No account, paid API or location access required. Optional Shortcuts integration for one-tap scan. No connection to DoorDash or Lime.

## Install on Windows
In GitHub Actions open the successful Build DashIQ iOS run, download DashIQ-iOS and extract DashIQ.ipa. Sign locally with a trusted installer such as [iLoader](https://iloader.app/). Connect and trust your unlocked iPhone, import the IPA, and follow developer trust and Developer Mode prompts. Never put credentials or pairing files in GitHub or chat. Free signing typically needs refreshing every seven days. Keep the same signing account and bundle identifier and install over an existing copy to preserve local data. The old v0.2 snapshot is left untouched. Use backup/v0.2.0 to rebuild the previous version.

## Shift map
Home starts at Chatswood. Pin area lets you choose a name, find it with Apple Maps or position the crosshair manually. Saving selects the area. Use the area menu or tap a marker and Wait here when you move. Locate is optional, uses one foreground fix and only centres the map. Smart location is a separate, optional shift setting. A pin represents the selected waiting zone, not the exact location of each offer. A fresh install starts without sample demand.

- Start a shift. Pause idle for breaks. The waiting clock runs between logged trips, including periods without offers. Log accepts and declines consistently. Complete trips to restart the clock, and end your shift when offline. Time spent on break still counts in the overall shift clock.
- Offers and Earnings use the last 84 days of logged activity grouped by area. Circles show relative intensity and do not imply a precise boundary. Net is completed pay minus variable travel costs, before pass costs and tax. Compare DoorDash and Uber Eats on the selected area.
- Pickups → Pin pickup links a restaurant to the current waiting area. Choose its logged name and check the branch before saving. Pickup markers summarise trips containing that name. A multi-restaurant trip contributes full figures to each merchant, so never sum the merchant rows.
- Select weekday and two-hour block for personal estimates. Each needs at least 30 minutes across two dates. The denominator includes quiet waiting periods. These are logged offers per waiting hour, not live platform data. After ten minutes idle, the app compares areas within 5 km with at least three logged offers in the same slot. A suggestion requires at least half an extra expected offer over 30 minutes after modelled travel, up to 15 minutes away. Travel uses centre distance, extra distance and your speed. Actual routes and demand can differ.
- Weather is optional. It fetches the current forecast hour from MET Norway using area coordinates rounded to 0.01 degrees, refreshes in the foreground and respects response caching. Rain is forecast precipitation for that hour. Wind is converted from m/s to km/h. [MET Norway](https://api.met.no/) data under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Map tiles and searches use Apple services. Your ledger remains local. Saved pins can be removed from the selected marker menu.

## Smart location and the last ride
Enable Smart location and start your shift with DashIQ visible. Allow location while using the app. During an active shift, background location can continue while another app is visible. Pause idle for breaks or end your shift to stop updates. DashIQ uses the latest reliable fix in memory, preferring existing area pins within about 400 metres. It creates approximate 0.005° cells at shift or offer milestones away from saved pins. No GPS route is saved. If GPS is unavailable or too imprecise, check the selected area manually.

Visible, recognised offers while waiting contribute time, area and platform to local counts. An explicit log replaces that signal. Earnings still require completion. Logging accept and completing a delivery tag those separate events. No access to driver app button presses. Activity that goes unlogged cannot be reconstructed.

Set a private Home pin at a nearby intersection using Ride home. Apple Maps receives the map region and, if requested, the endpoints for directions. The local pin is protected and excluded from backups. Use Forget home to remove it. Check bicycle route requests a cycling distance from Apple and estimates time using your e-bike speed. When unavailable the app shows a direct-distance estimate plus your extra distance setting. Navigation requests cycling only.

Switch on Finishing soon · heading home for estimated return times and trip rates including the unpaid trip back. If no destination is recognised, DashIQ automatically shows a rough range of return times and net hourly rates using the advertised trip distance and current waiting area or location. No manual entry is required. These are scenario estimates, not guaranteed bounds or actual cycling routes. Direction is unknown; overlapping return-rate ranges do not produce a preferred offer. Single drops can match an explicitly labelled destination to a named waiting area saved before starting capture. Verify the suggested area. For missing or stacked destinations, optionally refine the automatic range with a final drop area or temporary pin in Analyse. These quick comparisons use straight-line distances plus the travel allowance. They cannot account for route barriers, grades or road conditions.

## Live offers · Build 14 beta

Requires Xcode 27 and a physical iPhone on iOS 27 or newer for display capture. Earlier versions retain Analyse and manual entry. On Home, enable Speak verdicts if desired, tap Start display capture and approve full display in the system picker. Switch to the driver app to expose an offer. No Photos or Shortcuts setup is required. Only visible content is available. Other apps and notifications may be visible to the scanner. Stop before opening private content. Stop from Home or iOS screen sharing controls. Ending the shift also requests capture stop.

Vision reads at most about once per second (half as often under low power or serious thermal pressure). Only two matching readings with an offer action and delivery context qualify. Multiple amounts or distances, static screens without a second frame, protected content and ambiguous text can lead to missed offers. Matching numbers can still be wrong. No video files, mic input, uploads or automatic decisions. Home shows recent readings under a minute old. Focus puts the newest offer first, Compare shows up to four recent readings and Shift prioritises the earnings summary. Select the layout on Home or in Settings. The visual concepts are illustrative. Availability must be checked manually. Only logged offers enter history. Older logs are treated as DoorDash. Use Other when the platform is unclear. Fast Pay and promo counts exclude other platforms.

On iOS 27 tap Preview sample offers before starting capture to try the three native layouts without logging anything. Focus uses a dark green card, Compare uses blue and Shift switches to a light theme. Sample offers use your configured targets and vehicle costs. Exit preview before starting capture.

In Focus, a second known platform triggers a temporary two-offer view while both scans are at most 30 seconds old. It pairs the newest scan with the latest distinct platform. The rate difference uses estimated hourly net after travel costs. It does not imply either offer is still available. Logged scans leave the list. An active trip suppresses automatic comparison. Compare can show four unlogged scans under one minute old. A batch is one offer with multiple orders. Frames with multiple actionable cards are rejected to avoid mixing details. Try Preview sample offers → Simulate a second app offer.

### What a reading means
- Vision inspects portrait frames on this phone. It looks for a standalone Accept or Match action, delivery context, a single payout and a single distance. It requires two matching readings. Multiple competing offers or amounts are skipped. Offer availability is never inferred from a saved reading.
- Orders, pickup counts, and explicit delivery or drop-off counts are separate. Missing drop counts need confirmation. The editor suggests orders or one as a starting value. One restaurant can serve multiple orders. Pickup labels and familiar merchant words provide candidate names. Check these before saving, especially when there are map labels. Edit pickup names, platform, orders and pickups in trip completion. Remove any accidental personal details.
- Shown duration is the app estimate on the offer. Otherwise the model estimates travel, pickup time and extra drops. The model uses recorded waits after three entries for the same pickup group, pickup count and area. Estimates can be wrong. Add-ons need checking in the driver app.
- Tap Log accept only after accepting in the driver app. A quick log requires a known platform, explicit drop count, no conflicting reading and no active delivery. Review allows corrections. Logs preserve offered pay separately from final pay. Capture details shows local processing time for one sampled frame, not total offer latency. No raw frames, audio or full OCR transcripts are logged.

### Device checks before relying on this
- Cancel the picker, then start it. Check that the frame count advances when switching apps. Try a nonsensitive test screen showing Delivery, $12.50, 2.8 km, 15 min and Accept with a changing clock. Check one verdict and no duplicate. Try a second offer with different figures and then ambiguous prices.
- Check background audio, elapsed time to verdict, portrait orientation, temperature and battery over a short session. Verify that stopping clears the live panel and the system sharing indicator disappears.
- Check platform attribution, log a test offer, relaunch to verify saved state and delete the test entry. Confirm that pending trips block overlapping accepts. Use Analyse if capture misses a card.

## Optional legacy shortcut
Create a shortcut named DashIQ Scan with these actions:
1. Take Screenshot
2. Extract Text from Image (Screenshot)
3. URL Encode (Text from Image)
4. Text: type `dashiq://offer?text=` and append the URL Encoded Text magic variable directly (no space or newline).
5. Open URLs (Text from step 4).

Assign it to AssistiveTouch. It sends the recognised text directly to the native app and does not require a saved screenshot, photo permissions or an active shift. No network requests. Review any uncertain figures; recognised text is not persisted. The existing Photos scan remains a fallback. Test the shortcut with a non-sensitive example before relying on it while stopped.

## First ride
1. Try Analyse → Try an example. Clear it afterwards. Check area, vehicle, costs and targets in Settings. Enter prior completed deliveries excluding those logged here.
2. If using Lime, set the other shift fee to zero. Enter actual pass start, price, duration and minutes. Manually update used minutes from Lime. A pass is expensed on activation. Shift net excludes purchases before that shift.
3. Optionally enable speech and scan on return. Full Photos access allows automatic discovery of new screenshots. Limited access only sees permitted items. Use the photo button for individual images. During a shift leave a blank offer on Home, Analyse or Insights. Take a screenshot while safely stopped and switch back within 90 seconds. Any new screenshot may be processed locally. If it has not synced into Photos yet, tap Scan latest offer. No overlay or continuous background capture.
4. Check the numbers, including whether the payout covers all drops. Auto time uses your speed, extra distance, pickup wait and four minutes per additional drop. Trip net excludes fixed fees and tax. A strong result meets both thresholds, borderline meets at least 80% of both. OCR can make mistakes. Always decide in the driver app.
5. Log accept or decline here. Complete on Home, confirming actual pay, elapsed minutes, restaurant and optional wait. Review history on Insights. End the shift when offline. Earnings are estimates. v0.2 records lack historical cost and session details.
6. Promo and Fast Pay counters are personal tracking aids. Confirm eligibility, actual earnings and pass details in the respective apps.

## Build
Push to main or run Build DashIQ iOS manually. The workflow tests Swift models, generates the icon and Xcode project, compiles an unsigned release, then packages the IPA. Test on an iPhone before relying on Photos, haptics, audio or real-world recognition.
