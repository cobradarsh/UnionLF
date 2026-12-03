#!/bin/bash
# Runs Clear All inside the SpringBoard of an iOS simulator (16.4 when it can be had: the phone runs 16.5).
#
# Clear All hooks with the Objective-C runtime only, so the same sources build for the simulator with
# plain clang. The library goes into the simulator's SpringBoard through DYLD_INSERT_LIBRARIES and is
# driven through its command file (ClearAllDebug.m). The Clear All app itself is installed too, so its
# icon is on the Home Screen, and a small test app ("ShopDemo", probe/) receives REAL push notifications
# (`xcrun simctl push`), which BulletinBoard stores like any app's: those are the ones that would come
# back after a respring if clearing only took them off the screen.
#
# What it shows: the icon, a tap on it through SpringBoard's own tap handling clears every notification
# (real and made-in-SpringBoard ones, several apps), the app is NOT started by the tap, nothing comes back
# after SpringBoard restarts (while uncleared ones do), starting the app another way clears too and the
# app steps back, the test scope, the pill, and no crash.
#
# usage: tools/sim_test.sh [output folder] [wanted iOS version, e.g. 16.4]   (repository root, Mac with Xcode)
set -u
OUT="${1:-$PWD/sim-out}"
WANT="${2:-}"
mkdir -p "$OUT/run"
OUT="$(cd "$OUT" && pwd)"
RUN="$OUT/run"
rm -f "$RUN"/clearall_cmd.txt "$RUN"/ClearAll.log "$RUN"/ClearAll.boot "$RUN"/ClearAllApp.log
PROBE=com.adarsh.clearallprobe
APPID=com.adarsh.clearall
SAFARI=com.apple.mobilesafari

ARCH=$(uname -m)
SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
FLAGS="-arch $ARCH -mios-simulator-version-min=15.0 -isysroot $SDK -fobjc-arc -O1 -g -Wall -Wno-deprecated-declarations -Wno-unused-variable -Wno-unused-function"
echo "== build for the simulator ($ARCH)"
(
  xcrun --sdk iphonesimulator clang $FLAGS -dynamiclib -framework UIKit -framework Foundation -framework CoreGraphics -framework QuartzCore \
    -install_name /usr/lib/ClearAll.dylib -o "$OUT/ClearAll.dylib" \
    Tweak.m ClearAllCore.m ClearAllEngine.m ClearAllHooks.m ClearAllUI.m ClearAllArt.m ClearAllDebug.m || exit 1
  codesign -f -s - "$OUT/ClearAll.dylib" || exit 1
  APP="$OUT/ClearAllApp.app"
  rm -rf "$APP" && mkdir -p "$APP"
  xcrun --sdk iphonesimulator clang $FLAGS -framework UIKit -framework Foundation -framework CoreGraphics -o "$APP/ClearAllApp" app/main.m || exit 1
  cp app/Resources/* "$APP/"
  codesign -f -s - "$APP" || exit 1
  PAPP="$OUT/ClearAllProbe.app"
  rm -rf "$PAPP" && mkdir -p "$PAPP"
  xcrun --sdk iphonesimulator clang $FLAGS -framework UIKit -framework Foundation -framework CoreGraphics -framework UserNotifications -o "$PAPP/ClearAllProbe" probe/main.m || exit 1
  cp probe/Info.plist "$PAPP/Info.plist"
  codesign -f -s - "$PAPP" || exit 1
) > "$OUT/build.log" 2>&1
status=$?
cat "$OUT/build.log"
[ "$status" = "0" ] && [ -f "$OUT/ClearAll.dylib" ] || { echo "simulator build FAILED"; exit 1; }

echo "== pick a simulator (wanted iOS: ${WANT:-the oldest there is})"
PICK=$(xcrun simctl list -j | python3 tools/pick_sim.py "$WANT")
case "$PICK" in
  USE\|*)
    IFS='|' read -r _ UDID DEVNAME IOSVER <<< "$PICK" ;;
  CREATE\|*)
    IFS='|' read -r _ RUNTIME DEVTYPE IOSVER <<< "$PICK"
    DEVNAME="Clear All test (${DEVTYPE##*.})"
    UDID=$(xcrun simctl create "$DEVNAME" "$DEVTYPE" "$RUNTIME") || { echo "could not create a simulator for $RUNTIME"; exit 1; } ;;
  *)
    echo "no iPhone simulator runtime available"; xcrun simctl list runtimes; exit 1 ;;
esac
echo "simulator: $DEVNAME, iOS $IOSVER ($UDID)" | tee "$OUT/simulator.txt"

xcrun simctl boot "$UDID" 2>&1 | grep -v "current state: Booted" || true
xcrun simctl bootstatus "$UDID" -b > "$OUT/boot.log" 2>&1 || { tail -5 "$OUT/boot.log"; echo "simulator did not boot"; exit 1; }
xcrun simctl ui "$UDID" appearance dark > /dev/null 2>&1 || true
xcrun simctl status_bar "$UDID" override --time "9:41" --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 > /dev/null 2>&1 || true
xcrun simctl install "$UDID" "$OUT/ClearAllProbe.app" || echo "the probe app did not install"
xcrun simctl install "$UDID" "$OUT/ClearAllApp.app" || echo "the Clear All app did not install"
defaults write com.apple.CrashReporter DialogType none > /dev/null 2>&1 || true

REPORTS=~/Library/Logs/DiagnosticReports
mkdir -p "$REPORTS"
touch "$OUT/.before"
sb_pid() { xcrun simctl spawn "$UDID" launchctl list 2>/dev/null | awk '$3 == "com.apple.SpringBoard" { print $1 }'; }
collect_crashes() {
  local found=""
  for f in "$REPORTS"/*.ips; do
    [ -f "$f" ] && [ "$f" -nt "$OUT/.before" ] || continue
    cp "$f" "$OUT/" && found="$found $OUT/$(basename "$f")"
  done
  if [ -n "$found" ]; then echo "-- crash reports:"; python3 tools/ips_summary.py $found; else echo "-- no crash report"; fi
}
starts() { grep -c "started:" "$RUN/ClearAll.log" 2>/dev/null || echo 0; }

# (Re)start SpringBoard with the library in it. The variable goes away again once it is in, so that
# nothing started later carries the library. CLEARALL_DIR stays: the Clear All app writes its log there.
touch "$RUN/clearall_test"
xcrun simctl spawn "$UDID" launchctl setenv CLEARALL_DIR "$RUN"
xcrun simctl spawn "$UDID" launchctl setenv CLEARALL_NO_GUARD 1
xcrun simctl spawn "$UDID" launchctl setenv CLEARALL_PILL_IN_SHOTS 1     # the pill is a secure window: left out of screenshots otherwise
load_sb() {
  local before; before=$(starts)
  xcrun simctl spawn "$UDID" launchctl setenv DYLD_INSERT_LIBRARIES "$OUT/ClearAll.dylib"
  local old; old=$(sb_pid)
  echo "SpringBoard pid $old: restarting it"
  if [ -n "$old" ] && [ "$old" != "-" ]; then kill -9 "$old" 2>/dev/null || true
  else xcrun simctl spawn "$UDID" launchctl stop com.apple.SpringBoard || true; fi
  local ok=""
  for i in $(seq 1 90); do
    sleep 2
    if [ "$(starts)" -gt "$before" ]; then ok=yes; break; fi
  done
  xcrun simctl spawn "$UDID" launchctl unsetenv DYLD_INSERT_LIBRARIES || true
  [ -n "$ok" ] || return 1
  SBPID=$(sb_pid)
  sleep 15                                            # let SpringBoard finish starting and hand out stored notifications
  return 0
}

echo "== load Clear All into SpringBoard"
if ! load_sb; then
  echo "Clear All did NOT start inside SpringBoard"
  cat "$RUN/ClearAll.log" 2>/dev/null
  collect_crashes
  xcrun simctl io "$UDID" screenshot "$OUT/00-not-started.png" > /dev/null 2>&1 || true
  exit 1
fi
cat "$RUN/ClearAll.log"

MARKS=0
DEAD=""
cmd() {                                               # command lines, run in order by SpringBoard; returns when done
  local waited=0 mark
  [ -n "$DEAD" ] && return 0
  while [ -e "$RUN/clearall_cmd.txt" ] && [ "$waited" -lt 60 ]; do sleep 1; waited=$((waited + 1)); done
  MARKS=$((MARKS + 1)); mark="done$MARKS-$$"
  printf '%s\n' "$@" "mark $mark" > "$RUN/cmd.tmp"
  mv "$RUN/cmd.tmp" "$RUN/clearall_cmd.txt"
  waited=0
  while ! grep -q -F "mark: $mark" "$RUN/ClearAll.log" 2>/dev/null && [ "$waited" -lt 120 ]; do sleep 1; waited=$((waited + 1)); done
  if [ "$waited" -ge 120 ]; then
    DEAD=yes
    echo "  SpringBoard did not finish these in 2 minutes: $*  (pid now $(sb_pid), was $SBPID)"
  fi
  cp "$RUN/ClearAll.log" "$OUT/ClearAll.log" 2>/dev/null || true
  return 0
}
shot() {
  xcrun simctl io "$UDID" screenshot "$OUT/$1.png" > /dev/null 2>&1 || { echo "screenshot $1 failed"; return; }
  sips -s format jpeg -s formatOptions 78 -Z 1500 "$OUT/$1.png" --out "$OUT/$1.jpg" > /dev/null 2>&1 && rm -f "$OUT/$1.png"
  echo "  shot $1"
}
last() { grep -a -F "$1" "$RUN/ClearAll.log" 2>/dev/null | tail -1 | cut -c25-; }
count_now() {                                         # how many notifications SpringBoard holds now
  cmd "state apps"
  last 'state: ' | sed -n 's/^state: \([0-9][0-9]*\) notification.*/\1/p'
}
wait_count() {                                        # wait_count <n> [tries]: until SpringBoard holds n (restarts hand them out slowly)
  local want="$1" tries="${2:-8}" n=""
  for i in $(seq 1 "$tries"); do
    n=$(count_now)
    [ "$n" = "$want" ] && break
    sleep 3
  done
  echo "$n"
}
push() {                                              # push <title> <body> [badge]
  local badge=""
  [ -n "${3:-}" ] && badge=", \"badge\": $3"
  cat > "$RUN/push.json" <<EOF
{ "aps": { "alert": { "title": "$1", "body": "$2" }, "sound": "default", "category": "offer"$badge } }
EOF
  xcrun simctl push "$UDID" "$PROBE" "$RUN/push.json" > /dev/null 2>&1 || echo "  (simctl push failed)"
  sleep 2
}
badges_now() {                                        # how many apps show a badge now
  cmd "badges apps"
  last 'badges: ' | sed -n 's/^badges: \([0-9][0-9]*\) app.*/\1/p'
}
FAILED=0
pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1"; FAILED=$((FAILED + 1)); }
expect() {                                            # expect <what> <wanted> <got>
  if [ "$2" = "$3" ]; then pass "$1 ($3)"; else fail "$1: wanted $2, got '$3'"; fi
}
check() {                                             # check <what> <text that must be in the log>
  if grep -a -q -F "$2" "$RUN/ClearAll.log" 2>/dev/null; then pass "$1"; else fail "$1   (no \"$2\" in the log)"; fi
}

echo "== what this SpringBoard has"
cmd "impl launchFromIconView:withActions: IconManager" "impl _launchFromIconView:withActions: IconController" "impl destination:requestsClearingNotificationRequests: NCNotification" "state apps"
grep -a -E "hooks:|implementing|    [A-Z]|state:" "$RUN/ClearAll.log" | cut -c25- | tail -8

echo "== the icon"
cmd "page icon" "wait 1" "icon"
shot 00-home-screen-icon
echo "  $(last 'page')"; echo "  $(last 'icon:')"

echo "== ShopDemo may notify"
xcrun simctl launch "$UDID" "$PROBE" > /dev/null 2>&1 || echo "the probe app did not launch"
sleep 6
cmd "allow $PROBE" "wait 2"
echo "  $(last 'allow ')"
xcrun simctl terminate "$UDID" "$PROBE" > /dev/null 2>&1 || true
sleep 2

echo "== 1. notifications from two apps: 4 real pushes, 2 made in SpringBoard"
push "Order shipped" "Your parcel is on its way."
push "Sale tonight" "Up to 40% off from 8 PM."
push "Price drop" "An item in your cart is cheaper."
push "Delivered" "Your parcel was left at the door." 3
cmd "notify $SAFARI Reading list | Two articles saved." "notify $SAFARI Tab sync | Tabs from your Mac." "badge $SAFARI 5"
N1=$(wait_count 6)
expect "six notifications are held" 6 "$N1"
echo "  $(last 'state: ')"
B1=$(badges_now)
expect "two apps show a badge (ShopDemo's from a push, Safari's set in SpringBoard)" 2 "$B1"
echo "  $(last 'badges: ')"
cmd "cover on" "wait 2"
shot 01-notification-centre
cmd "cover off" "wait 1.5"

echo "== 2. control: without clearing, the real ones come back after a SpringBoard restart"
load_sb || { echo "SpringBoard did not come back with Clear All"; fail "restart 1"; }
N2=$(wait_count 4 10)
expect "the 4 real pushes are back after a restart" 4 "$N2"
echo "  $(last 'state: ')"
badges_now > /dev/null
echo "  $(last 'badges: ')"
if last 'badges: ' | grep -q "$PROBE=3"; then pass "the pushed badge is back after a restart too"; else fail "the pushed badge did not survive a restart (control)"; fi
cmd "badge $SAFARI 5"
cmd "notify $SAFARI Reading list | Two articles saved." "notify $SAFARI Tab sync | Tabs from your Mac."
N3=$(wait_count 6)
expect "six again before the tap" 6 "$N3"

echo "== 3. a tap on the Clear All icon"
cmd "home" "wait 1" "page icon" "wait 1" "icon" "tap"
shot 02-after-tap-pill
cmd "wait 1"
N4=$(count_now)
expect "nothing is left after the tap" 0 "$N4"
echo "  $(last 'clear (')"
check "the tap went through SpringBoard's own icon handling" "clear (icon): 6 of 6 from 2 app(s)"
check "both badges went with them" "badges 2 of 2 cleared"
B4=$(badges_now)
expect "no badge left after the tap" 0 "$B4"
if [ -f "$RUN/ClearAllApp.log" ]; then fail "the tap started the Clear All app: $(cat "$RUN/ClearAllApp.log" | tr '\n' ' ')"; else pass "the tap did not start the app"; fi
cmd "cover on" "wait 2"
shot 03-notification-centre-empty
cmd "cover off" "wait 1.5"

echo "== 4. after another restart nothing comes back"
load_sb || { echo "SpringBoard did not come back with Clear All"; fail "restart 2"; }
sleep 6
N5=$(wait_count 0 4)
expect "still nothing after a restart (cleared for good, not just hidden)" 0 "$N5"
echo "  $(last 'state: ')"
B5=$(badges_now)
expect "and no badge came back after the restart" 0 "$B5"
echo "  $(last 'badges: ')"

echo "== 5. the app started some other way (as from Spotlight)"
push "Back in stock" "The shoes you liked are back."
push "Coupon" "Use SAVE10 at checkout."
push "Reminder" "Your cart is waiting." 2
cmd "notify $SAFARI Shared with you | A link from a friend."
N6=$(wait_count 4)
expect "four before the app starts" 4 "$N6"
cmd "launch" "wait 3"
shot 04-after-app-launch
N7=$(wait_count 0 3)
expect "nothing left after the app asked" 0 "$N7"
echo "  $(last 'clear (app)')"
check "SpringBoard cleared for the app" "clear (app): 4 of 4"
B7=$(badges_now)
expect "no badge left after the app asked" 0 "$B7"
if grep -q "SpringBoard answered" "$RUN/ClearAllApp.log" 2>/dev/null; then pass "the app got the answer and stepped back"; else fail "the app got no answer: $(cat "$RUN/ClearAllApp.log" 2>/dev/null | tr '\n' ' ')"; fi
cat "$RUN/ClearAllApp.log" 2>/dev/null | sed 's/^/  app: /'

echo "== 6. the test scope touches one app only"
push "Flash sale" "Starts in ten minutes."
push "Wishlist" "Two items dropped in price."
cmd "notify $SAFARI One | One." "notify $SAFARI Two | Two."
wait_count 4 > /dev/null
cmd "scope $SAFARI" "clear" "scope off"
N8=$(count_now)
expect "only Safari's two went" 2 "$N8"
echo "  $(last 'state: ')"
cmd "clear"
N9=$(count_now)
expect "and then the rest" 0 "$N9"

echo "== 7. the pill, with nothing to clear and with a made-up count"
cmd "home" "wait 1" "page icon" "wait 1" "tap"
shot 05-pill-nothing-to-clear
echo "  $(last 'clear (icon)')"
cmd "wait 3" "toast All clear | 23 notifications and 4 badges cleared" "wait 0.6"
shot 06-pill

echo "== checks"
check "both launch methods were hooked" "hooks: icon manager 1, icon controller 1"
check "the icon view was found" "icon: SBIconView"

cp "$RUN/ClearAll.log" "$OUT/ClearAll.log" 2>/dev/null || true
cp "$RUN/ClearAllApp.log" "$OUT/ClearAllApp.log" 2>/dev/null || true
echo "== ClearAll.log"
cat "$OUT/ClearAll.log" 2>/dev/null
collect_crashes
xcrun simctl shutdown "$UDID" > /dev/null 2>&1 || true
if ls "$OUT"/SpringBoard*.ips > /dev/null 2>&1; then echo "SpringBoard crashed during the test: see the crash reports"; exit 1; fi
if [ -n "$DEAD" ]; then echo "SpringBoard stopped answering test commands part of the way through"; exit 1; fi
n=$(starts)
echo "Clear All started $n time(s) (3 expected: the first load and two restarts)"
[ "$n" = "3" ] || { echo "SpringBoard restarted on its own during the test"; exit 1; }
if grep -a -q "threw" "$OUT/ClearAll.log" 2>/dev/null; then echo "an exception was caught: see the log"; grep -a "threw" "$OUT/ClearAll.log" | head; exit 1; fi
if [ "$FAILED" != "0" ]; then echo "$FAILED check(s) failed"; exit 1; fi
echo "all checks passed"
exit 0
