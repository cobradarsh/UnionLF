#!/bin/bash
# What does Shani write to disk for the same notifications, before and after the fix?
#
# Shani 1.0.0, as installed on the phone, and the build in this folder are loaded in turn into
# the SpringBoard of the same iOS simulator. Each finds Shani's files in the shape they had on
# the phone (tools/io_seed.py: state.plist 43 KB for 12 apps, the busiest app's log 150 KB),
# gets the same notifications, and is restarted with notifications held, which is when iOS
# hands every stored notification out again.
#
# The measure is the kernel's own: the bytes of file pages SpringBoard has dirtied
# (ri_logical_writes, read with tools/iometer.c). It is the count iOS holds against SpringBoard's
# 1 GB a day, and it is for the whole process, so each step is also done with nothing to do
# (a start with nothing held, 30 idle seconds) to show what SpringBoard writes by itself.
# The simulator's SpringBoard is a process of the Mac: same kernel family as the phone's, and
# on Apple silicon the same 16 KB pages (4 KB on an Intel Mac, where everything costs less).
#
# usage: tools/io_bench.sh <output folder> <wanted iOS, e.g. 16.4> <folder with the 1.0.0 sources>
#        N_NEW=100 N_HELD=40 SETTLE=45 in the environment change the amounts
#        (run from the repository root, on a Mac with Xcode)
set -u
OUT="${1:?usage: io_bench.sh <output folder> <iOS> <1.0.0 sources>}"
WANT="${2:-}"
BEFORE_SRC="${3:?usage: io_bench.sh <output folder> <iOS> <1.0.0 sources>}"
N_NEW="${N_NEW:-100}"
N_HELD="${N_HELD:-40}"
SETTLE="${SETTLE:-45}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
PROBE=com.adarsh.shaniprobe
TEXT="Your order has been shipped and will reach you by tomorrow evening. Track it in the app. Flat 50 back on your next recharge, today only."
APPS="$PROBE"
for i in 01 02 03 04 05 06 07 08 09 10 11; do APPS="$APPS com.example.shani.app$i"; done

ARCH=$(uname -m)
SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
FLAGS="-arch $ARCH -mios-simulator-version-min=15.0 -isysroot $SDK -fobjc-arc -O1 -g -Wall -Wno-deprecated-declarations -Wno-unused-variable -Wno-unused-function -Wno-unused-but-set-variable"

echo "== build ($ARCH, page $(pagesize 2>/dev/null || getconf PAGESIZE) bytes, $(sw_vers -productName 2>/dev/null) $(sw_vers -productVersion 2>/dev/null))"
build_dylib() {                                       # build_dylib <source folder> <dylib>
  ( cd "$1" && xcrun --sdk iphonesimulator clang $FLAGS -dynamiclib \
      -framework UIKit -framework Foundation -framework CoreGraphics -framework QuartzCore \
      -install_name /usr/lib/Shani.dylib -o "$2" Tweak.m Shani*.m ) || return 1
  codesign -f -s - "$2" || return 1
}
mkdir -p "$OUT/before" "$OUT/after"
{
  echo "-- 1.0.0 from $BEFORE_SRC"; build_dylib "$BEFORE_SRC" "$OUT/before/Shani.dylib" || echo "BUILD FAILED: before"
  echo "-- this folder";            build_dylib "$PWD" "$OUT/after/Shani.dylib" || echo "BUILD FAILED: after"
  APP="$OUT/ShaniProbe.app"; rm -rf "$APP"; mkdir -p "$APP"
  xcrun --sdk iphonesimulator clang $FLAGS -framework UIKit -framework Foundation -framework CoreGraphics -framework UserNotifications \
    -o "$APP/ShaniProbe" probe/main.m && cp probe/Info.plist "$APP/Info.plist" && codesign -f -s - "$APP" || echo "BUILD FAILED: probe"
  clang -O1 -o "$OUT/iometer" tools/iometer.c || echo "BUILD FAILED: iometer"
} > "$OUT/build.log" 2>&1
cat "$OUT/build.log"
if grep -q "BUILD FAILED" "$OUT/build.log" || [ ! -f "$OUT/before/Shani.dylib" ] || [ ! -f "$OUT/after/Shani.dylib" ] || [ ! -x "$OUT/iometer" ]; then
  echo "build FAILED"; exit 1
fi

echo "== pick a simulator (wanted iOS: ${WANT:-the oldest there is})"
PICK=$(xcrun simctl list -j | python3 tools/pick_sim.py "$WANT")
case "$PICK" in
  USE\|*)
    IFS='|' read -r _ UDID DEVNAME IOSVER <<< "$PICK" ;;
  CREATE\|*)
    IFS='|' read -r _ RUNTIME DEVTYPE IOSVER <<< "$PICK"
    DEVNAME="Shani test (${DEVTYPE##*.})"
    UDID=$(xcrun simctl create "$DEVNAME" "$DEVTYPE" "$RUNTIME") || { echo "could not create a simulator for $RUNTIME"; exit 1; } ;;
  *)
    echo "no iPhone simulator runtime available"; xcrun simctl list runtimes; exit 1 ;;
esac
echo "simulator: $DEVNAME, iOS $IOSVER ($UDID), Mac $ARCH, memory page $(pagesize 2>/dev/null || getconf PAGESIZE) bytes" | tee "$OUT/simulator.txt"
xcrun simctl boot "$UDID" 2>&1 | grep -v "current state: Booted" || true
xcrun simctl bootstatus "$UDID" -b > "$OUT/boot.log" 2>&1 || { tail -5 "$OUT/boot.log"; echo "simulator did not boot"; exit 1; }
tail -2 "$OUT/boot.log"
defaults write com.apple.CrashReporter DialogType none > /dev/null 2>&1 || true
REPORTS=~/Library/Logs/DiagnosticReports
mkdir -p "$REPORTS"
touch "$OUT/.before"

# ---- helpers ----
sb_pid() { xcrun simctl spawn "$UDID" launchctl list 2>/dev/null | awk '$3 == "com.apple.SpringBoard" { print $1 }'; }
meter() {                                             # "<bytes of file pages dirtied> <bytes to disk>" of SpringBoard since it started
  local pid; pid=$(sb_pid)
  if [ -n "$pid" ] && [ "$pid" != "-" ]; then "$OUT/iometer" "$pid" 2>/dev/null || echo "0 0"; else echo "0 0"; fi
}
count() { local n; n=$(grep -c -F "$1" "$RUN/Shani.log" 2>/dev/null); echo "${n:-0}"; }
last() { grep -F "$1" "$RUN/Shani.log" 2>/dev/null | tail -1 | cut -c21-; }
note() { echo "$*" >> "$NUM"; echo "  [$*]"; }         # note <what> <numbers…>
own() {                                               # "<bytes> <bytes charged in whole pages>" Shani itself wrote since SpringBoard started (1.0.1's "io"; 1.0.0 cannot say)
  last '  io: lines=' | tr ' ' '\n' | grep '^total=' | sed 's/total=//; s:/: :'
}
start_sb() {                                          # start_sb <dylib>: SpringBoard restarted with that library in it
  local before now old i
  before=$(count "started:")
  xcrun simctl spawn "$UDID" launchctl setenv DYLD_INSERT_LIBRARIES "$1"
  xcrun simctl spawn "$UDID" launchctl setenv SHANI_DIR "$RUN"
  xcrun simctl spawn "$UDID" launchctl setenv SHANI_NO_GUARD 1
  old=$(sb_pid)
  if [ -n "$old" ] && [ "$old" != "-" ]; then kill -9 "$old" 2>/dev/null || true
  else xcrun simctl spawn "$UDID" launchctl stop com.apple.SpringBoard || true; fi
  now=$before
  for i in $(seq 1 90); do
    sleep 2
    now=$(count "started:")
    [ "$now" -gt "$before" ] && break
  done
  xcrun simctl spawn "$UDID" launchctl unsetenv DYLD_INSERT_LIBRARIES || true
  if [ "$now" -gt "$before" ]; then echo "  SpringBoard pid $(sb_pid) (was $old), Shani started"; return 0; fi
  echo "  Shani did NOT start in SpringBoard"; return 1
}
MARKS=0
DEAD=""
cmd() {                                               # command lines, run in order by SpringBoard; returns when they are done
  local waited=0 mark
  [ -n "$DEAD" ] && return 0
  while [ -e "$RUN/shani_cmd.txt" ] && [ "$waited" -lt 60 ]; do sleep 1; waited=$((waited + 1)); done
  MARKS=$((MARKS + 1)); mark="done$MARKS-$$"
  printf '%s\n' "$@" "mark $mark" > "$RUN/cmd.tmp"
  mv "$RUN/cmd.tmp" "$RUN/shani_cmd.txt"
  waited=0
  while ! grep -q -F "mark: $mark" "$RUN/Shani.log" 2>/dev/null && [ "$waited" -lt 180 ]; do sleep 1; waited=$((waited + 1)); done
  if [ "$waited" -ge 180 ]; then DEAD=yes; echo "  SpringBoard did not finish these in 3 minutes: $(printf '%s; ' "$@" | cut -c1-200)"; fi
  return 0
}
push() {                                              # push <title> <body>: a real push notification to the probe app
  cat > "$RUN/push.json" <<EOF
{ "aps": { "alert": { "title": "$1", "body": "$2" }, "sound": "default", "category": "offer" } }
EOF
  xcrun simctl push "$UDID" "$PROBE" "$RUN/push.json" > /dev/null 2>&1 || echo "  (simctl push failed)"
  sleep 0.7
}
delta() {                                             # delta <what> <l0> <d0>: what was written since those two readings
  local l d
  read -r l d <<< "$(meter)"
  note "$1" $((l - $2)) $((d - $3))
}

run_variant() {                                       # run_variant <before|after>
  local name="$1" dylib="$OUT/$1/Shani.dylib" l0 d0 holds i round
  V="$OUT/$name"; RUN="$V/run"; NUM="$V/numbers.txt"
  rm -rf "$RUN"; mkdir -p "$RUN"; : > "$NUM"
  MARKS=0; DEAD=""
  echo; echo "=================== $name"
  # the same beginning for both: none of Shani's settings, no notification of the test app's in the system
  xcrun simctl spawn "$UDID" defaults delete com.adarsh.shani > /dev/null 2>&1 || true
  xcrun simctl uninstall "$UDID" "$PROBE" > /dev/null 2>&1 || true
  xcrun simctl install "$UDID" "$OUT/ShaniProbe.app" || echo "the probe app did not install"

  echo "-- first start (no files yet)"
  start_sb "$dylib" || return 1
  sleep 15
  xcrun simctl launch "$UDID" "$PROBE" > /dev/null 2>&1 || echo "the probe app did not launch"
  sleep 6
  cmd "allow $PROBE" "wait 2"
  echo "  $(last 'allow ')"
  xcrun simctl terminate "$UDID" "$PROBE" > /dev/null 2>&1 || true
  sleep 2
  # the list first (Shani keeps state only for apps on it), then files in the phone's shape, then a start that reads them
  cmd "set minutes 600" "set mode 0" "set release 0" "apps $APPS" "sync" "wait 2"
  python3 tools/io_seed.py "$RUN" "$PROBE" > /dev/null 2> "$V/seed.txt"; sed 's/^/  /' "$V/seed.txt"

  echo "-- start with the phone's files, nothing held"
  start_sb "$dylib" || return 1
  sleep "$SETTLE"
  cmd "sync" "state" "io"
  sleep 3
  note start_nothing_held $(meter)
  note own_start_nothing_held $(own)
  echo "  $(last 'state:' | cut -c1-160)"

  echo "-- 30 seconds of nothing"
  read -r l0 d0 <<< "$(meter)"
  sleep 30
  delta idle_30s "$l0" "$d0"

  echo "-- $N_NEW notifications for the app whose hold is open"
  local lines=()
  for i in $(seq 1 "$N_NEW"); do lines+=("notify $PROBE Offer $i | $TEXT"); done
  holds=$(count "hold $PROBE until")
  read -r l0 d0 <<< "$(meter)"
  cmd "${lines[@]}" "sync" "io"
  sleep 8
  delta new_notifications "$l0" "$d0"
  note own_after_new $(own)
  note new_notifications_held $(( $(count "hold $PROBE until") - holds ))

  echo "-- $N_HELD real push notifications for it (these are stored by iOS, and held by Shani)"
  holds=$(count "hold $PROBE until")
  read -r l0 d0 <<< "$(meter)"
  for i in $(seq 1 "$N_HELD"); do push "Order $i" "$TEXT"; done
  sleep 3
  cmd "sync" "state" "io"
  sleep 5
  delta real_pushes "$l0" "$d0"
  note own_after_pushes $(own)
  note real_pushes_held $(( $(count "hold $PROBE until") - holds ))
  echo "  $(last 'state:' | cut -c1-160)"

  for round in 1 2; do
    echo "-- start number $round with those held: iOS hands them out again"
    holds=$(count "hold $PROBE until")
    start_sb "$dylib" || return 1
    sleep "$SETTLE"
    cmd "sync" "state" "io"
    sleep 3
    note "start_with_held_$round" $(meter)
    note "own_start_with_held_$round" $(own)
    note "handed_out_again_$round" $(( $(count "hold $PROBE until") - holds ))
    echo "  $(last 'state:' | cut -c1-160)"
    [ "$name" = "after" ] && echo "  $(last '  io: lines=')"
  done

  cmd "notelog $PROBE"
  echo "  as Shani reads the app's log: $(last 'notelog ' | cut -c1-120)"
  echo "  as tools/notelog.py reads it: $(python3 tools/notelog.py "$RUN/Shani/log" "$PROBE" --count)"
  note starts "$(count 'in SpringBoard (pid')"
  note threw "$(count 'threw')"
  echo "  files:"; ls -l "$RUN/Shani" "$RUN/Shani/log" 2>/dev/null | awk 'NF >= 9 { printf "    %9d  %s\n", $5, $9 }'
  cp "$RUN/Shani.log" "$V/Shani.log" 2>/dev/null || true
  mkdir -p "$V/data" && cp -R "$RUN/Shani" "$V/data/" 2>/dev/null || true
  [ -n "$DEAD" ] && { echo "  SpringBoard stopped answering during $name"; return 1; }
  return 0
}

FAILED=0
run_variant before || FAILED=$((FAILED + 1))
run_variant after || FAILED=$((FAILED + 1))

xcrun simctl spawn "$UDID" launchctl unsetenv DYLD_INSERT_LIBRARIES > /dev/null 2>&1 || true
found=""
for f in "$REPORTS"/*.ips; do
  [ -f "$f" ] && [ "$f" -nt "$OUT/.before" ] || continue
  cp "$f" "$OUT/" && found="$found $OUT/$(basename "$f")"
done
if [ -n "$found" ]; then echo "-- crash reports:"; python3 tools/ips_summary.py $found; else echo "-- no crash report"; fi
xcrun simctl shutdown "$UDID" > /dev/null 2>&1 || true

echo
echo "== result ($(cat "$OUT/simulator.txt"))"
python3 - "$OUT" "$N_NEW" "$N_HELD" <<'EOF' | tee "$OUT/summary.txt"
import json, os, sys
out, n_new, n_held = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
def load(name):
    rows = {}
    try:
        for line in open(os.path.join(out, name, "numbers.txt")):
            parts = line.split()
            if parts:
                rows[parts[0]] = [int(x) for x in parts[1:] if x.lstrip("-").isdigit()]
    except OSError:
        pass
    return rows
b, a = load("before"), load("after")
def kb(rows, key, i=0):
    v = rows.get(key)
    return None if not v or len(v) <= i else v[i] / 1024.0
def cell(v):
    return "%12s" % ("-" if v is None else "%.0f KB" % v)
def row(label, key):
    print("%-58s %s %s   | %s %s" % (label, cell(kb(b, key)), cell(kb(a, key)), cell(kb(b, key, 1)), cell(kb(a, key, 1))))
print("%-58s %12s %12s   | %12s %12s" % ("file pages dirtied by SpringBoard (the kernel's count)", "1.0.0", "this build", "to disk 1.0.0", "this build"))
row("a start with nothing held (whole start, 45 s)", "start_nothing_held")
row("30 seconds of nothing", "idle_30s")
row("%d notifications for an app whose hold is open" % n_new, "new_notifications")
row("%d real push notifications, held" % n_held, "real_pushes")
row("a start with those held, first", "start_with_held_1")
row("a start with those held, second", "start_with_held_2")
def minus(rows, key):
    x, y = kb(rows, key), kb(rows, "start_nothing_held")
    return None if x is None or y is None else x - y
for r in ("1", "2"):
    print("%-58s %s %s" % ("  of which for the held notifications (start %s)" % r, cell(minus(b, "start_with_held_" + r)), cell(minus(a, "start_with_held_" + r))))
print()
print("Of that, what Shani itself wrote, by its own count (this build only; 1.0.0 keeps none):")
def own(key, base=None):
    v, w = a.get(key), a.get(base) if base else [0, 0]
    if not v or len(v) < 2 or w is None or len(w) < 2:
        return "-"
    return "%d bytes, charged as %d KB of pages" % (v[0] - w[0], (v[1] - w[1]) / 1024)
print("  %-56s %s" % ("the start with nothing held", own("own_start_nothing_held")))
print("  %-56s %s" % ("the %d notifications" % n_new, own("own_after_new", "own_start_nothing_held")))
print("  %-56s %s" % ("the %d real pushes" % n_held, own("own_after_pushes", "own_after_new")))
print("  %-56s %s" % ("the first start with them held", own("own_start_with_held_1")))
print("  %-56s %s" % ("the second", own("own_start_with_held_2")))
print()
for label, key in (("notifications held of the %d sent inside SpringBoard" % n_new, "new_notifications_held"),
                   ("real pushes held of the %d sent" % n_held, "real_pushes_held"),
                   ("handed out again by iOS at the first start with them held", "handed_out_again_1"),
                   ("handed out again at the second", "handed_out_again_2"),
                   ("SpringBoard starts during the run (4 are the test's own)", "starts"),
                   ("exceptions caught", "threw")):
    print("%-58s %12s %12s" % (label, (b.get(key) or ["-"])[0], (a.get(key) or ["-"])[0]))
json.dump({"before": b, "after": a, "n_new": n_new, "n_held": n_held}, open(os.path.join(out, "summary.json"), "w"), indent=1)
EOF
if ls "$OUT"/SpringBoard*.ips > /dev/null 2>&1; then echo "SpringBoard crashed during the measurement: see the crash reports"; exit 1; fi
if [ "$FAILED" != "0" ]; then echo "$FAILED variant(s) did not run to the end"; exit 1; fi
exit 0
