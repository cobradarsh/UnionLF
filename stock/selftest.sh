#!/bin/bash
# Runs the app on the iOS Simulator: the self-test (out/selftest.txt) and pictures of its screens (out/shots).
# The keyboard is switched on the way Settings does it and opened once in a text box of the app, so the pictures
# show that iOS registers and starts it. Typing into other apps is not exercised here; see stock/README.md.
set -uo pipefail
cd "$(dirname "$0")"
APP=out/sim/Wingman.app
BID=com.adarsh.wingmanapp
mkdir -p out/shots

# The newest iOS that has the wanted iPhone (a Pro Max unless WA_SIM_DEVICE names another). A runtime that only
# holds a folding iPhone is not taken first: its two screens need a display number for every picture.
DEV=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
want = sys.argv[1]
d = json.load(sys.stdin)["devices"]
def version(runtime):                       # ...SimRuntime.iOS-27-2 -> (27, 2)
    return tuple(int(n) for n in re.findall(r"[0-9]+", runtime.rsplit(".", 1)[-1]))
phones = [(version(rt), dev) for rt in d if "iOS" in rt for dev in d[rt] if dev["name"].startswith("iPhone")]
phones.sort(key=lambda p: p[0], reverse=True)
best = None
for ok in (lambda n: want in n, lambda n: "Duo" not in n and "Fold" not in n, lambda n: True):
    for _, dev in phones:
        if ok(dev["name"]):
            best = dev["udid"]
            break
    if best: break
print(best or "")' "${WA_SIM_DEVICE:-Pro Max}")
[ -n "$DEV" ] || { echo "no iPhone simulator on this machine"; xcrun simctl list devices available; exit 1; }
xcrun simctl list devices available | grep "$DEV" | tee out/shots/device.txt || true      # which iPhone the pictures are of

xcrun simctl boot "$DEV" || true
xcrun simctl bootstatus "$DEV" -b | tail -1
xcrun simctl install "$DEV" "$APP"
xcrun simctl privacy "$DEV" grant photos "$BID" || true
xcrun simctl addmedia "$DEV" App/sample-chat.png || true
# Switch the Wingman keyboard on: Settings keeps the keyboards that are on in this list. iOS only shows the ones
# it has registered, which is what the self-test (9.) and the keyboard picture then tell.
xcrun simctl spawn "$DEV" defaults write -g AppleKeyboards -array "en_US@sw=QWERTY;hw=Automatic" "emoji@sw=Emoji" "$BID.keyboard" \
  || echo "NOTE: the keyboard could not be switched on in this Simulator"
echo "keyboards switched on: $(xcrun simctl spawn "$DEV" defaults read -g AppleKeyboards 2>&1 | tr -s ' \n' ' ')"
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
# iOS's own word on the keyboard: the app's page in Settings has a Keyboards row when the extension is registered,
# and (where the address still works) the list of keyboards itself.
# The Wingman keyboard itself, in a text box of the app, with what iOS logs about it meanwhile.
rm -f "$DATA/Documents/keyboard-check.txt"
xcrun simctl spawn "$DEV" log stream --style compact --level debug \
  --predicate 'eventMessage CONTAINS[c] "wingmanapp.keyboard" OR process == "WingmanKeyboard"' > out/shots/keyboard-log.txt 2>&1 &
LOGPID=$!
WAIT=10 shot 6-keyboard-early light -wa-screen keyboard
sleep 14
xcrun simctl io "$DEV" screenshot out/shots/7-keyboard-open.png || true
kill "$LOGPID" >/dev/null 2>&1 || true
cp "$DATA/Documents/keyboard-check.txt" out/shots/keyboard-check.txt 2>/dev/null || echo "no keyboard check was written" > out/shots/keyboard-check.txt
echo "=== keyboard check ==="; cat out/shots/keyboard-check.txt
echo "what iOS logged about the keyboard ($(wc -l < out/shots/keyboard-log.txt) lines, the last 40):"
tail -40 out/shots/keyboard-log.txt | cut -c1-320
grep -q "^iOS has the Wingman keyboard: yes" out/shots/keyboard-check.txt \
  || echo "NOTE: iOS did not offer the Wingman keyboard in this Simulator"
xcrun simctl shutdown "$DEV" || true
ls -la out/shots
ls out/shots/*.png >/dev/null 2>&1 || echo "NOTE: no pictures were taken on this Simulator"

grep -q "ALL PASSED" out/selftest.txt || { echo "SELF-TEST DID NOT PASS"; exit 1; }
grep -q "^5. photos: full access" out/selftest.txt || echo "NOTE: Photos access could not be given on this Simulator, so reading pictures from Photos was not exercised"
