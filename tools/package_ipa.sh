#!/usr/bin/env bash
# Packages the unsigned app twice and checks everything a sideload depends on.
#   DashIQ.ipa          app plus Live Activity and Control Centre extension
#   DashIQ-Lite.ipa     same app without the extension, in case a signing tool rejects it
set -euo pipefail
app="$1"
plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Info.plist"; }
check() { [ "$1" = "$2" ] || { echo "::error::$3 is '$1', expected '$2'"; exit 1; }; }

check "$(plist "$app" CFBundleIdentifier)" com.dashiq.native.personal "Bundle identifier"
check "$(plist "$app/PlugIns/DashIQWidgets.appex" CFBundleIdentifier)" com.dashiq.native.personal.widgets "Extension identifier"
check "$(plist "$app" CFBundleVersion)" "$(plist "$app/PlugIns/DashIQWidgets.appex" CFBundleVersion)" "Extension build number"
for key in NSScreenCaptureUsageDescription NSLocationWhenInUseUsageDescription NSPhotoLibraryUsageDescription NSSupportsLiveActivities; do plist "$app" "$key" > /dev/null; done
plist "$app" UIBackgroundModes | grep -q screen-capture
for file in graph.bin merchants.tsv suburbs.tsv; do find "$app" -name "$file" | grep -q . || { echo "::error::$file missing from the app"; exit 1; }; done
! strings "$app/DashIQ" | grep -q "Tap to view the details" || { echo "::error::Sample data was compiled into the release"; exit 1; }

pack() { rm -rf Payload; mkdir Payload; cp -R "$app" Payload/DashIQ.app; [ "$2" = full ] || rm -rf Payload/DashIQ.app/PlugIns; rm -f "$1"; zip -qry "$1" Payload; }
pack DashIQ.ipa full
pack DashIQ-Lite.ipa lite
rm -rf Payload
echo "Version $(plist "$app" CFBundleShortVersionString) ($(plist "$app" CFBundleVersion))"
du -h DashIQ.ipa DashIQ-Lite.ipa
