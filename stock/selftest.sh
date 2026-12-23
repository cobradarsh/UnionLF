#!/bin/bash
# Runs the app on the iOS Simulator: the self-test (out/selftest.txt) and pictures of its screens (out/shots).
# Then a UI test goes through the Settings app to Add New Keyboard, looks for Wingman in that list, adds it and
# opens it in a text box of the app. Typing into other apps is not exercised here; see stock/README.md.
set -uo pipefail
cd "$(dirname "$0")"
APP=out/sim/Wingman.app
BID=com.adarsh.wingmanapp
mkdir -p out/shots

# The newest iOS that has the wanted iPhone (a Pro Max unless WA_SIM_DEVICE names another). A runtime that only
# holds a folding iPhone is not taken first: its two screens need a display number for every picture.
DEV=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
want, want_os = sys.argv[1], sys.argv[2]         # want_os: "" = the newest, or a version such as 27.0
d = json.load(sys.stdin)["devices"]
def version(runtime):                       # ...SimRuntime.iOS-27-2 -> (27, 2)
    return tuple(int(n) for n in re.findall(r"[0-9]+", runtime.rsplit(".", 1)[-1]))
phones = [(version(rt), dev) for rt in d if "iOS" in rt for dev in d[rt] if dev["name"].startswith("iPhone")]
if want_os:
    phones = [p for p in phones if ".".join(str(n) for n in p[0]) == want_os]
phones.sort(key=lambda p: p[0], reverse=True)
best = None
for ok in (lambda n: want in n, lambda n: "Duo" not in n and "Fold" not in n, lambda n: True):
    for _, dev in phones:
        if ok(dev["name"]):
            best = dev["udid"]
            break
    if best: break
print(best or "")' "${WA_SIM_DEVICE:-Pro Max}" "${WA_SIM_OS:-}")
[ -n "$DEV" ] || { echo "no iPhone simulator on this machine${WA_SIM_OS:+ with iOS $WA_SIM_OS}"; xcrun simctl list devices available; exit 1; }
xcrun simctl list devices available | grep -B40 "$DEV" | grep "^-- " | tail -1 | tee out/shots/ios.txt || true   # which iOS it runs
xcrun simctl list devices available | grep "$DEV" | tee out/shots/device.txt || true      # which iPhone the pictures are of

xcrun simctl boot "$DEV" || true
xcrun simctl bootstatus "$DEV" -b | tail -1
xcrun simctl install "$DEV" "$APP"
xcrun simctl privacy "$DEV" grant photos "$BID" || true
xcrun simctl addmedia "$DEV" App/sample-chat.png || true
echo "keyboard extensions iOS has registered (pluginkit):"
xcrun simctl spawn "$DEV" pluginkit -m -v -p com.apple.keyboard-service 2>&1 | tee out/shots/pluginkit.txt | sed 's/^/  /' \
  || echo "  (pluginkit is not in this Simulator)"
sleep 3
DATA=$(xcrun simctl get_app_container "$DEV" "$BID" data)
TCC="$HOME/Library/Developer/CoreSimulator/Devices/$DEV/data/Library/TCC/TCC.db"
tcc_rows() { sqlite3 "$TCC" "select service, auth_value, auth_reason, auth_version from access where client='$BID'" 2>&1 || true; }

run_selftest() {
  xcrun simctl terminate "$DEV" "$BID" >/dev/null 2>&1 || true
  rm -f "$DATA/Documents/selftest.txt"
  xcrun simctl launch "$DEV" "$BID" -wa-selftest 1
  for i in $(seq 1 90); do
    grep -q "SELFTEST DONE" "$DATA/Documents/selftest.txt" 2>/dev/null && break
    sleep 2
  done
  cp "$DATA/Documents/selftest.txt" out/selftest.txt 2>/dev/null || echo "NO SELF-TEST OUTPUT" > out/selftest.txt
}

echo "=== self-test ==="
echo "Photos permission as the Simulator recorded it: $(tcc_rows)"
run_selftest
if ! grep -q "^5. photos: full access" out/selftest.txt; then
  # The Simulator's own grant did not reach the app: write the permission into its store while it is off.
  grep "^5. photos" out/selftest.txt || true
  xcrun simctl shutdown "$DEV" || true
  sqlite3 "$TCC" "update access set auth_value=2, auth_reason=2, auth_version=2 where service='kTCCServicePhotos' and client='$BID'" 2>&1 || true
  if [ -z "$(sqlite3 "$TCC" "select 1 from access where service='kTCCServicePhotos' and client='$BID'" 2>/dev/null)" ]; then
    sqlite3 "$TCC" "insert into access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier, flags) values ('kTCCServicePhotos', '$BID', 0, 2, 2, 2, 'UNUSED', 0)" 2>&1 || true
  fi
  echo "Photos permission after writing it by hand: $(tcc_rows)"
  xcrun simctl boot "$DEV" || true
  xcrun simctl bootstatus "$DEV" -b | tail -1
  run_selftest
fi
cat out/selftest.txt
xcrun simctl io "$DEV" screenshot out/shots/1-home.png || true

shot() {   # name, appearance, launch switches...
  local name=$1 look=$2; shift 2
  xcrun simctl terminate "$DEV" "$BID" >/dev/null 2>&1 || true
  xcrun simctl ui "$DEV" appearance "$look" || true
  xcrun simctl launch "$DEV" "$BID" "$@" >/dev/null
  sleep "${WAIT:-6}"
  xcrun simctl io "$DEV" screenshot "out/shots/$name.png" || true
}
shot 2-try-dark dark -wa-screen try
shot 3-replies-dark dark -wa-screen replies
shot 4-try-light light -wa-screen try
shot 5-home-light light
shot 6-typing-dark dark -wa-screen typing      # 1.0.15: the letters, a few words typed and a swipe drawn
shot 7-typing-light light -wa-screen typing
shot 8-last-dark dark -wa-screen last          # 1.0.20: "Last replies" above the vibes
# iOS's own word on the keyboard: the app's page in Settings has a Keyboards row when the extension is registered,
# and (where the address still works) the list of keyboards itself.
# The check a person would do: Settings > General > Keyboard > Keyboards > Add New Keyboard, is Wingman there?
# The UI test (UITests/WASettingsUITests.m) writes out/shots/settings-check.txt and a picture of every page.
echo "=== Settings check ==="
xcrun simctl terminate "$DEV" "$BID" >/dev/null 2>&1 || true
rm -f "$DATA/Documents/keyboard-check.txt"
xcrun simctl spawn "$DEV" log stream --style compact \
  --predicate '(eventMessage CONTAINS[c] "wingmanapp.keyboard" AND NOT eventMessage CONTAINS "AppleKeyboards") OR process == "WingmanKeyboard"' \
  > out/shots/keyboard-log.txt 2>&1 &
LOGPID=$!
TEST_RUNNER_WA_SHOTS="$PWD/out/shots" xcodebuild test -project Wingman.xcodeproj -scheme WingmanUITests \
  -destination "id=$DEV" -derivedDataPath "$PWD/build/uitest" \
  CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="" PROVISIONING_PROFILE_SPECIFIER="" \
  > out/uitest.log 2>&1 || true
kill "$LOGPID" >/dev/null 2>&1 || true
grep -E "Test Case|error:|\*\* TEST|Testing failed|XCTAssert" out/uitest.log | cut -c1-260 | tail -25
tail -150 out/uitest.log > out/shots/uitest-log-end.txt
cat out/shots/settings-check.txt 2>/dev/null || echo "NOTE: the Settings check wrote nothing (see uitest-log-end.txt)"
cp "$DATA/Documents/keyboard-check.txt" out/shots/keyboard-check.txt 2>/dev/null || true
echo "what iOS logged about the keyboard ($(wc -l < out/shots/keyboard-log.txt) lines, the last 30):"
tail -30 out/shots/keyboard-log.txt | cut -c1-320
ls "$HOME/Library/Logs/DiagnosticReports" 2>/dev/null | grep -i wingman | sed 's/^/crash report: /' || true
grep -q "^Wingman is in the list of keyboards: yes" out/shots/settings-check.txt 2>/dev/null \
  || echo "NOTE: Settings did not list the Wingman keyboard in this Simulator, or the check did not get that far"
xcrun simctl shutdown "$DEV" || true
ls -la out/shots
ls out/shots/*.png >/dev/null 2>&1 || echo "NOTE: no pictures were taken on this Simulator"

grep -q "ALL PASSED" out/selftest.txt || { echo "SELF-TEST DID NOT PASS"; exit 1; }
grep -q "^5. photos: full access" out/selftest.txt || echo "NOTE: Photos access could not be given on this Simulator, so reading pictures from Photos was not exercised"
