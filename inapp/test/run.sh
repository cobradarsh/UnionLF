#!/bin/bash
# Runs ChatLab (a made-up chat app with Wingman's library in it) on the iOS Simulator. Does for it what an app cannot do
# itself: takes pictures of the screen and puts another app in front for a while. Results in out/lab.
# usage: test/run.sh [all] [part] [dating] [guard] [asan]      only these rounds; without a name every one, in this order
set -uo pipefail
cd "$(dirname "$0")/.."
BID=com.adarsh.whatsapp.lab
OUT=$PWD/out/lab
mkdir -p "$OUT"
ROUNDS=" ${*:-all part dating guard asan} "
wanted() { case "$ROUNDS" in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

DEV=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
d = json.load(sys.stdin)["devices"]
def version(runtime): return tuple(int(n) for n in re.findall(r"[0-9]+", runtime.rsplit(".", 1)[-1]))
phones = sorted(((version(rt), dev["name"], dev["udid"]) for rt in d if "iOS" in rt for dev in d[rt]
                 if dev["name"].startswith("iPhone")), reverse=True)
best = [p for p in phones if "Pro Max" in p[1]] or [p for p in phones if "Duo" not in p[1] and "Fold" not in p[1]] or phones
print(best[0][2] if best else "")')
[ -n "$DEV" ] || { echo "no iPhone simulator on this machine"; xcrun simctl list devices available; exit 1; }
xcrun simctl list devices available | grep -B40 "$DEV" | grep "^-- " | tail -1
xcrun simctl list devices available | grep "$DEV"

defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false || true
xcrun simctl boot "$DEV" || true
xcrun simctl bootstatus "$DEV" -b | tail -1
for dom in com.apple.keyboard.ContinuousPath com.apple.keyboard.preferences com.apple.Preferences; do     # the "slide to type" card
  xcrun simctl spawn "$DEV" defaults write $dom DidShowContinuousPathIntroduction -bool true || true
  xcrun simctl spawn "$DEV" defaults write $dom DidShowGestureKeyboardIntroduction -bool true || true
done
xcrun simctl ui "$DEV" appearance light || true
# The app that comes in front in one of the tests: its very first start in a new Simulator can take two minutes.
SECONDS=0; xcrun simctl launch "$DEV" com.apple.Preferences >/dev/null 2>&1 || true
sleep 2; xcrun simctl terminate "$DEV" com.apple.Preferences >/dev/null 2>&1 || true
echo "Settings opened once, $SECONDS seconds"

DATA=""
lab() {   # name of the results, seconds at most, what to test
  local name=$1 most=$2 what=$3
  xcrun simctl terminate "$DEV" "$BID" >/dev/null 2>&1 || true
  DATA=$(xcrun simctl get_app_container "$DEV" "$BID" data)
  rm -f "$DATA"/Documents/ask-* "$DATA/Documents/lab.txt" "$DATA/Documents/back-now"
  xcrun simctl launch --stderr="$OUT/$name-stderr.txt" "$DEV" "$BID" -lab "$what" || return 1
  local end=$((SECONDS + most))
  while [ $SECONDS -lt $end ]; do
    for f in "$DATA"/Documents/ask-*; do
      [ -e "$f" ] || continue
      case "$(basename "$f")" in
        ask-shot-*) xcrun simctl io "$DEV" screenshot "$OUT/$name-$(basename "$f" | cut -c10-).png" >/dev/null 2>&1; rm -f "$f" ;;
        ask-away)   xcrun simctl launch "$DEV" com.apple.Preferences >/dev/null
                    for i in $(seq 45); do [ -e "$DATA/Documents/back-now" ] && break; sleep 1; done; sleep 2
                    xcrun simctl launch "$DEV" "$BID" >/dev/null; sleep 1; rm -f "$f" ;;
      esac
    done
    grep -q "LAB DONE" "$DATA/Documents/lab.txt" 2>/dev/null && break
    sleep 0.2
  done
  cp "$DATA/Documents/lab.txt" "$OUT/$name.txt" 2>/dev/null || echo "NO OUTPUT" > "$OUT/$name.txt"
  cp "$DATA/Documents/Wingman.log" "$OUT/$name-wingman.log" 2>/dev/null || true
  for p in capture white forbids part closedpart; do cp "$DATA/Documents/$p.png" "$OUT/$name-$p.png" 2>/dev/null || true; done
  cp "$DATA/Documents/scroll.json" "$OUT/$name-scroll.json" 2>/dev/null || true
}
reports() { ls -t "$HOME/Library/Logs/DiagnosticReports" 2>/dev/null | grep -i "^ChatLab" || true; }

BAD=0
xcrun simctl install "$DEV" out/sim/ChatLab.app
if wanted all; then
echo "=== everything, as it is built for the phone ==="
lab all 780 all
cat "$OUT/all.txt"
grep -q "LAB DONE: .* 0 failed" "$OUT/all.txt" || BAD=1
echo "--- Wingman's own log"; cat "$OUT/all-wingman.log" 2>/dev/null
fi
if wanted part; then
echo "=== a part of the page, framed with a finger ==="
lab part 600 part
cat "$OUT/part.txt"
grep -q "LAB DONE: .* 0 failed" "$OUT/part.txt" || BAD=1
echo "--- Wingman's own log"; grep "part:" "$OUT/part-wingman.log" 2>/dev/null
fi
if wanted dating; then
echo "=== a dating app's pages ==="
lab dating 600 dating
cat "$OUT/dating.txt"
grep -q "LAB DONE: .* 0 failed" "$OUT/dating.txt" || BAD=1
fi
CRASHED=$(reports | head -1)
if [ -n "$CRASHED" ]; then echo "IT CRASHED: $CRASHED"; cp "$HOME/Library/Logs/DiagnosticReports/$CRASHED" "$OUT/"; BAD=1; fi

if wanted guard; then
echo "=== the start guard: three starts that end at once, then two normal ones ==="
xcrun simctl uninstall "$DEV" "$BID"; xcrun simctl install "$DEV" out/sim/ChatLab.app
for i in 1 2 3; do lab "die$i" 20 die; tail -1 "$OUT/die$i.txt"; sleep 1; done
lab guard1 25 guard; tail -2 "$OUT/guard1.txt"
lab guard2 25 guard; tail -2 "$OUT/guard2.txt"
grep -q "bubble: none" "$OUT/guard1.txt" || { echo "FAIL: the fourth start should have been without Wingman"; BAD=1; }
grep -q "bubble: there" "$OUT/guard2.txt" || { echo "FAIL: the fifth start should have had it again"; BAD=1; }
grep -h "held back" "$OUT/guard1-wingman.log" || true
fi

if wanted asan; then
echo "=== the model list, replies and parts of a page, every memory access checked ==="
xcrun simctl uninstall "$DEV" "$BID"; xcrun simctl install "$DEV" out/sim-asan/ChatLab.app
lab asan 720 models
cat "$OUT/asan.txt"
grep -q "LAB DONE: .* 0 failed" "$OUT/asan.txt" || BAD=1
if grep -q "ERROR: AddressSanitizer" "$OUT/asan-stderr.txt" 2>/dev/null; then echo "MEMORY FAULT:"; grep -A25 "ERROR: AddressSanitizer" "$OUT/asan-stderr.txt" | head -40; BAD=1; fi
xcrun otool -L out/sim-asan/ChatLab.app/Frameworks/Wingman.dylib | grep -i asan || { echo "NOTE: that build has no address checks"; BAD=1; }
fi

xcrun simctl shutdown "$DEV" || true
rm -f "$OUT"/die*-wingman.log 2>/dev/null
for r in $(reports | head -4); do cp "$HOME/Library/Logs/DiagnosticReports/$r" "$OUT/" || true; done      # three of them are the guard's
ls -la "$OUT"
[ $BAD = 0 ] && echo "ALL OF IT PASSED:$ROUNDS" || { echo "SOMETHING DID NOT PASS"; exit 1; }
