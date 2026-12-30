#!/usr/bin/env bash
# Launches the simulator build with sample data and captures every main screen.
set -euo pipefail
app="$1"; mkdir -p screens
device=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
found = [(r, d) for r, ds in json.load(sys.stdin)["devices"].items() if "iOS-27" in r for d in ds if d["name"] in ("iPhone 17", "iPhone 16", "iPhone 17e")]
print(sorted(found, key=lambda x: (x[0], x[1]["name"]))[-1][1]["udid"])')
xcrun simctl boot "$device"; xcrun simctl bootstatus "$device" -b
xcrun simctl status_bar "$device" override --time 18:41 --batteryState charged --batteryLevel 82 || true
xcrun simctl install "$device" "$app"
xcrun simctl privacy "$device" grant location com.dashiq.native.personal || true
xcrun simctl location "$device" set -33.7969,151.1832 || true
shot() {
  xcrun simctl terminate "$device" com.dashiq.native.personal 2>/dev/null || true
  xcrun simctl launch "$device" com.dashiq.native.personal -sample "$1" -appearance "$2"
  sleep "$3"
  xcrun simctl io "$device" screenshot "screens/$1-$2.png"
}
shot ready Dark 25
for name in live offer compare trip insights ledger setup; do shot "$name" Dark 11; done
shot offer Sunlight 11
shot live Sunlight 11
xcrun simctl spawn "$device" log show --last 5m --predicate 'process == "DashIQ" AND messageType >= 16' --style compact | tail -40 > screens/faults.txt || true
