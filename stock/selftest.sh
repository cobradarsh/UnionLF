#!/bin/bash
# Runs the app on the iOS Simulator: the self-test (out/selftest.txt) and pictures of its screens (out/shots).
# The keyboard extension itself is not exercised here; see stock/README.md.
set -uo pipefail
cd "$(dirname "$0")"
APP=out/sim/Wingman.app
BID=com.adarsh.wingmanapp
mkdir -p out/shots

DEV=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
best = None
for runtime in sorted(d, reverse=True):
    if "iOS" not in runtime: continue
    for dev in d[runtime]:
        if dev["name"].startswith("iPhone") and "Pro Max" in dev["name"]: best = best or dev["udid"]
    for dev in d[runtime]:
        if dev["name"].startswith("iPhone"): best = best or dev["udid"]
    if best: break
print(best or "")')
[ -n "$DEV" ] || { echo "no iPhone simulator on this machine"; xcrun simctl list devices available; exit 1; }
xcrun simctl list devices available | grep "$DEV" || true

xcrun simctl boot "$DEV" || true
xcrun simctl bootstatus "$DEV" -b
xcrun simctl install "$DEV" "$APP"
xcrun simctl privacy "$DEV" grant photos "$BID" || true
xcrun simctl addmedia "$DEV" App/sample-chat.png || true
sleep 3

echo "=== self-test ==="
xcrun simctl launch "$DEV" "$BID" -wa-selftest 1
DATA=$(xcrun simctl get_app_container "$DEV" "$BID" data)
for i in $(seq 1 90); do
  grep -q "SELFTEST DONE" "$DATA/Documents/selftest.txt" 2>/dev/null && break
  sleep 2
done
cp "$DATA/Documents/selftest.txt" out/selftest.txt 2>/dev/null || echo "NO SELF-TEST OUTPUT" > out/selftest.txt
cat out/selftest.txt
xcrun simctl io "$DEV" screenshot out/shots/1-home.png || true

shot() {   # name, appearance, launch switches...
  local name=$1 look=$2; shift 2
  xcrun simctl terminate "$DEV" "$BID" >/dev/null 2>&1 || true
  xcrun simctl ui "$DEV" appearance "$look" || true
  xcrun simctl launch "$DEV" "$BID" "$@" >/dev/null
  sleep 6
  xcrun simctl io "$DEV" screenshot "out/shots/$name.png" || true
}
shot 2-try-dark dark -wa-screen try
shot 3-replies-dark dark -wa-screen replies
shot 4-try-light light -wa-screen try
shot 5-home-light light
xcrun simctl shutdown "$DEV" || true
ls -la out/shots

grep -q "ALL PASSED" out/selftest.txt || { echo "SELF-TEST DID NOT PASS"; exit 1; }
