#!/bin/bash
# Noir Scroll in an iOS simulator: a dark list like Settings with the tweak loaded, its scroll bar
# checked in code (colour, the gold ramp inside the bar, settings changed live) and in pixels
# rendered from the window, plus screenshots. bench/harness.m does the checks.
#
#   none    no tweak: iOS's own bar, the yardstick
#   ramp    default settings: Gold Ramp, Full
#   solid   Solid Gold, Soft, from the settings file
#   live    settings changed while the bar is on screen: Solid Subtle, off, Gold Ramp Soft
#
# What this cannot show: ElleKit loading it on the phone, other apps' own scroll bar colours.
#
# usage: tools/sim_test.sh [output folder] [wanted iOS version, e.g. 16.4]   (repo root, a Mac)
set -u
OUT="${1:-$PWD/sim-out}"
WANT="${2:-}"
mkdir -p "$OUT/run"
OUT="$(cd "$OUT" && pwd)"
RUN="$OUT/run"
BUNDLE=com.adarsh.noirscrollharness

ARCH=$(uname -m)
SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
FLAGS="-arch $ARCH -mios-simulator-version-min=15.0 -isysroot $SDK -fobjc-arc -O2 -g -Wall -Wno-deprecated-declarations"
echo "== build for the simulator ($ARCH)"
APP="$OUT/NSHarness.app"
(
  set -x
  xcrun --sdk iphonesimulator clang $FLAGS -DNOIRSCROLL_TEST -dynamiclib -framework UIKit -framework Foundation -framework QuartzCore     -install_name @rpath/NoirScroll.dylib -o "$OUT/NoirScroll.dylib" Tweak.m || exit 1
  rm -rf "$APP"; mkdir -p "$APP"
  xcrun --sdk iphonesimulator clang $FLAGS -framework UIKit -framework Foundation -framework CoreGraphics -framework QuartzCore     -o "$APP/NSHarness" bench/harness.m || exit 1
  cp bench/Info.plist "$APP/Info.plist"
  cp "$OUT/NoirScroll.dylib" "$APP/"
  codesign -f -s - "$APP/NoirScroll.dylib" || exit 1
  codesign -f -s - "$APP" || exit 1
) > "$OUT/build.log" 2>&1
status=$?
cat "$OUT/build.log"
[ "$status" = "0" ] && [ -f "$APP/NSHarness" ] || { echo "simulator build FAILED"; exit 1; }

echo "== pick a simulator (wanted iOS: ${WANT:-the oldest there is})"
PICK=$(xcrun simctl list -j | WANT="$WANT" python3 -c '
import json, os, re, sys
data = json.load(sys.stdin)
want = os.environ.get("WANT", "")
runtimes = []
for rt in data.get("runtimes", []):
    ident = rt.get("identifier", "")
    if "SimRuntime.iOS-" not in ident or not rt.get("isAvailable", False):
        continue
    version = tuple(int(x) for x in re.findall(r"\d+", rt.get("version", "0"))[:2])
    runtimes.append((version, ident, rt))
if not runtimes:
    sys.exit(0)
runtimes.sort()
chosen = None
if want:
    wanted = tuple(int(x) for x in re.findall(r"\d+", want)[:2])
    for version, ident, rt in runtimes:
        if version[:len(wanted)] == wanted:
            chosen = (version, ident, rt)
if chosen is None:
    chosen = runtimes[0]                       # the oldest iOS on offer is the nearest to 16.5
version, ident, rt = chosen
best = None
for dev in data.get("devices", {}).get(ident, []):
    name = dev.get("name", "")
    if not name.startswith("iPhone") or not dev.get("isAvailable", True):
        continue
    score = (name == "iPhone 14 Pro Max", "Pro Max" in name, "Plus" in name, "Pro" in name, name)
    if best is None or score > best[0]:
        best = (score, dev["udid"], name)
label = "%d.%d" % (version[0], version[1])
if best:
    print("USE|%s|%s|%s" % (best[1], best[2], label))
else:
    types = [t.get("identifier", "") for t in rt.get("supportedDeviceTypes", [])] or [t.get("identifier", "") for t in data.get("devicetypes", [])]
    phones = [t for t in types if "iPhone" in t]
    pick = "com.apple.CoreSimulator.SimDeviceType.iPhone-14-Pro-Max"
    if pick not in phones and phones:
        pick = sorted(phones, key=lambda t: ("Pro-Max" in t, t))[-1]
    print("CREATE|%s|%s|%s" % (ident, pick, label))
')
case "$PICK" in
  USE\|*)
    IFS='|' read -r _ UDID DEVNAME IOSVER <<< "$PICK" ;;
  CREATE\|*)
    IFS='|' read -r _ RUNTIME DEVTYPE IOSVER <<< "$PICK"
    DEVNAME="Noir Scroll test (${DEVTYPE##*.})"
    UDID=$(xcrun simctl create "$DEVNAME" "$DEVTYPE" "$RUNTIME") || { echo "could not create a simulator for $RUNTIME"; exit 1; } ;;
  *)
    echo "no iPhone simulator runtime available"; xcrun simctl list runtimes; exit 1 ;;
esac
echo "simulator: $DEVNAME, iOS $IOSVER ($UDID)" | tee "$OUT/simulator.txt"

xcrun simctl boot "$UDID" 2>&1 | grep -v "current state: Booted" || true
xcrun simctl bootstatus "$UDID" -b > "$OUT/boot.log" 2>&1 || { tail -5 "$OUT/boot.log"; echo "simulator did not boot"; exit 1; }
tail -2 "$OUT/boot.log"
# the same picture every time: dark like the phone, and a clock that stands still
xcrun simctl ui "$UDID" appearance dark > /dev/null 2>&1 || true
xcrun simctl status_bar "$UDID" override --time "9:41" --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 > /dev/null 2>&1 || true
xcrun simctl install "$UDID" "$APP" || { echo "install failed"; exit 1; }

REPORTS=~/Library/Logs/DiagnosticReports
mkdir -p "$REPORTS"
touch "$OUT/.before"
app_running() { xcrun simctl spawn "$UDID" launchctl list 2>/dev/null | grep -q "$BUNDLE"; }
CONTAINER=$(xcrun simctl get_app_container "$UDID" "$BUNDLE" app)
PREFS="$RUN/prefs.plist"

run_variant() {                                       # run_variant <variant>
  local variant="$1" finished="" i req name
  rm -f "$RUN"/done-* "$RUN"/shot-request-* "$RUN/result-$variant.txt" "$PREFS"
  xcrun simctl terminate "$UDID" "$BUNDLE" > /dev/null 2>&1 || true
  sleep 1
  SIMCTL_CHILD_NS_VARIANT="$variant" SIMCTL_CHILD_NS_OUT="$RUN" SIMCTL_CHILD_NS_DYLIB="$CONTAINER/NoirScroll.dylib"     SIMCTL_CHILD_NOIRSCROLL_PREFS="$PREFS" xcrun simctl launch "$UDID" "$BUNDLE" > /dev/null 2>&1     || { echo "  $variant: launch failed"; return 1; }
  for i in $(seq 1 240); do                           # up to two minutes
    for req in "$RUN"/shot-request-*; do
      [ -e "$req" ] || continue
      name="${req##*/shot-request-}"
      xcrun simctl io "$UDID" screenshot "$OUT/shot-$name.png" > /dev/null 2>&1 || echo "  screenshot $name failed"
      rm -f "$req"
    done
    if [ -e "$RUN/done-$variant" ]; then finished=yes; break; fi
    if [ $((i % 10)) = 0 ] && ! app_running; then
      sleep 1
      [ -e "$RUN/done-$variant" ] && finished=yes
      break
    fi
    sleep 0.5
  done
  cp "$RUN/result-$variant.txt" "$OUT/result-$variant.txt" 2> /dev/null || true
  echo "---- $variant"
  cat "$OUT/result-$variant.txt" 2> /dev/null
  if [ -z "$finished" ]; then echo "  $variant: did NOT finish"; return 1; fi
  grep -q "^FAIL" "$OUT/result-$variant.txt" && return 1
  return 0
}

failed=0
for variant in none ramp solid live; do
  run_variant "$variant" || failed=1
done
xcrun simctl terminate "$UDID" "$BUNDLE" > /dev/null 2>&1 || true

for f in "$REPORTS"/NSHarness*.ips; do
  [ -f "$f" ] && [ "$f" -nt "$OUT/.before" ] || continue
  cp "$f" "$OUT/"; echo "crash report: $(basename "$f")"; python3 tools/ips_summary.py "$f" || true; failed=1
done

# the bar, cut out of each screenshot and enlarged, for looking at side by side
for f in "$OUT"/shot-*.png; do
  [ -f "$f" ] || continue
  w=$(sips -g pixelWidth "$f" | awk '/pixelWidth/{print $2}'); h=$(sips -g pixelHeight "$f" | awk '/pixelHeight/{print $2}')
  sips -c "$h" 60 --cropOffset 0 $((w - 60)) "$f" --out "${f%.png}-bar.png" > /dev/null 2>&1 || true
done
xcrun simctl shutdown "$UDID" > /dev/null 2>&1 || true
grep -h "^PASS\|^FAIL" "$OUT"/result-*.txt | sort | uniq -c | sort -rn | head -60
if [ "$failed" != "0" ]; then echo "== Noir Scroll simulator check FAILED"; exit 1; fi
echo "== Noir Scroll simulator check passed"
