#!/bin/bash
# Vaidya against a made-up SpringBoard on the Mac: a folder with tweaks, dpkg's lists, and a process that dies while the bad tweak is there.
set -uo pipefail
cd "$(dirname "$0")/.."
T=$1/vaidya; mkdir -p "$T"
WARN=(-Wall -Wextra -Werror -Wno-unused-parameter -Wno-deprecated-declarations -Wno-missing-field-initializers)
clang "${WARN[@]}" -o "$T/logic" tests/test_vaidya.c vaidya/VaidyaLogic.c && "$T/logic" || exit 1
clang "${WARN[@]}" -o "$T/FakeBoard" tests/fakeboard.c || exit 1
clang "${WARN[@]}" -fobjc-arc -fsanitize=address -DKIT_NAME=Vaidya -DKIT_ID=vaidya -DKIT_VERSION=1.0.0 -framework Foundation \
    -o "$T/vaidyad" kit/Kit.m vaidya/main.m vaidya/VaidyaLogic.c vaidya/VaidyaPick.m || exit 1
failed=0
check() { if eval "$2"; then echo "PASS  $1"; else echo "FAIL  $1"; failed=1; fi; }

filter() { printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Filter</key><dict><key>%s</key><array><string>%s</string></array></dict></dict></plist>' "${2:-Bundles}" "$1"; }
make_root() {                                              # five packages; of the tweaks in SpringBoard Bad came last
    rm -rf "$SAPTA_DIR"; mkdir -p "$SAPTA_DIR"
    R=$SAPTA_DIR/root; TI=$R/usr/lib/TweakInject; mkdir -p "$TI" "$R/var/lib/dpkg/info" "$R/var/mobile" "$R/reports"
    : > "$R/var/lib/dpkg/status"
    local ago=0
    for p in Old:com.example.old:com.apple.springboard:900 Cls:com.example.cls:MadeUpClass:600 Bad:com.example.bad:com.apple.springboard:30 App:com.example.app:net.whatsapp.WhatsApp:5 ElleKitPart:ellekit:com.apple.springboard:1; do
        IFS=: read -r lib pkg bundle ago <<< "$p"
        echo x > "$TI/$lib.dylib"; filter "$bundle" "$([ $lib = Cls ] && echo Classes)" > "$TI/$lib.plist"
        printf '/.\n/Library/MobileSubstrate/DynamicLibraries\n/Library/MobileSubstrate/DynamicLibraries/%s.dylib\n' "$lib" > "$R/var/lib/dpkg/info/$pkg.list"
        touch -t "$(date -v-"${ago}"S +%Y%m%d%H%M.%S)" "$R/var/lib/dpkg/info/$pkg.list" "$TI/$lib.dylib" "$TI/$lib.plist"
        printf 'Package: %s\nName: %s Tweak\nVersion: 1\n\n' "$pkg" "$lib" >> "$R/var/lib/dpkg/status"
    done
}
board() { (while [ -e "$SAPTA_DIR/go" ]; do "$T/FakeBoard" "$TI" "$@"; sleep "${PAUSE:-0.3}"; done) 2>/dev/null & }     # how it ends, and after how many seconds
stop_all() { rm -f "$SAPTA_DIR/go"; sudo pkill -x FakeBoard; sudo pkill -x vaidyad; wait 2>/dev/null; sleep 0.5; }

for how in abort kill report late; do                      # report: judged five seconds later, late: ten, while the next ones run and die
    export SAPTA_DIR=$T/$how SAPTA_PROCESS=FakeBoard
    make_root; touch "$SAPTA_DIR/go"
    echo 1 > "$SAPTA_DIR/Quiet.boot"; echo 3 > "$SAPTA_DIR/three.txt"
    [ $how = kill ] && touch "$SAPTA_DIR/vaidya_test"       # a plain SIGKILL counts only with the marker
    echo "-- list"; "$T/vaidyad" list
    check "$how: the newest change that loads into SpringBoard is Bad" "'$T/vaidyad' list | head -1 | grep -q 'Bad Tweak'"
    check "$how: the loader itself is not in the list, nor is a tweak for an app" "! '$T/vaidyad' list | grep -q 'ElleKitPart\|App Tweak'"
    check "$how: one with a filter for classes is" "'$T/vaidyad' list | grep -q 'Cls Tweak'"
    sudo --preserve-env=SAPTA_DIR,SAPTA_PROCESS "$T/vaidyad" & sleep 1
    board $how
    for _ in $(seq 70); do [ -e "$TI/Bad.dylib.vaidya" ] && break; sleep 0.5; done
    sleep 4
    check "$how: Bad was turned off" "[ -e '$TI/Bad.dylib.vaidya' ] && [ -e '$TI/Bad.plist.vaidya' ] && [ ! -e '$TI/Bad.dylib' ]"
    check "$how: the others were left alone" "[ -e '$TI/Old.dylib' ] && [ -e '$TI/App.dylib' ] && [ -e '$TI/ElleKitPart.dylib' ]"
    A=$(pgrep -x FakeBoard | head -1); sleep 4; B=$(pgrep -x FakeBoard | head -1)
    check "$how: SpringBoard stays up now ($A)" "[ -n '$A' ] && [ '$A' = '$B' ]"
    check "$how: no safe mode" "[ ! -e '$R/var/mobile/.eksafemode' ]"
    tr '\n' ',' < "$SAPTA_DIR/guarded.txt"; echo
    check "$how: a tweak that stepped aside in the loop is running again" "[ \"\$(tail -1 '$SAPTA_DIR/guarded.txt')\" = runs ] && [ ! -e '$SAPTA_DIR/Guarded.boot' ]"
    check "$how: counts that are not at three stay as they are" "[ \"\$(cat '$SAPTA_DIR/Quiet.boot')\" = 1 ] && [ \"\$(cat '$SAPTA_DIR/three.txt')\" = 3 ]"
    notifyutil -p com.adarsh.vaidya/on; sleep 2.5
    check "$how: turned on again from Settings" "[ -e '$TI/Bad.dylib' ] && [ -e '$TI/Bad.plist' ]"
    stop_all
    sudo cat "$SAPTA_DIR/Vaidya.log"; sudo cat "$SAPTA_DIR/Vaidya.log" > "test-logs/vaidya-$how.log"
done

# the newest change is not the reason: two more bad starts lead to safe mode
export SAPTA_DIR=$T/safe SAPTA_PROCESS=FakeBoard
make_root; touch "$SAPTA_DIR/go"
echo x > "$TI/Newer.dylib"; filter com.apple.springboard > "$TI/Newer.plist"    # a loose file, put there just now
sudo --preserve-env=SAPTA_DIR,SAPTA_PROCESS "$T/vaidyad" & sleep 1
board abort
for _ in $(seq 60); do [ -e "$R/var/mobile/.eksafemode" ] && break; sleep 0.5; done
check "wrong suspect: Newer was turned off first" "sudo grep -q 'turned off Newer ' '$SAPTA_DIR/Vaidya.log'"
check "wrong suspect: then safe mode" "[ -e '$R/var/mobile/.eksafemode' ]"
check "wrong suspect: Newer is on again, Bad was never off" "[ -e '$TI/Newer.dylib' ] && [ -e '$TI/Newer.plist' ] && [ ! -e '$TI/Newer.dylib.vaidya' ] && [ -e '$TI/Bad.dylib' ]"
for _ in $(seq 36); do sudo grep -q 'alert: ' "$SAPTA_DIR/Vaidya.log" && break; sleep 0.5; done
check "wrong suspect: one message, and it says so" "[ \"\$(sudo grep 'alert: ' '$SAPTA_DIR/Vaidya.log' | grep -c 'Newer changed last, but turning it off did not help')\" = 1 ] && ! sudo grep -q 'alert: Newer is off' '$SAPTA_DIR/Vaidya.log'"
stop_all
sudo cat "$SAPTA_DIR/Vaidya.log" | tee "test-logs/vaidya-safe.log"

# the next SpringBoard begins before the tweak is turned off (3,000 packages to look through), and lives on with it
export SAPTA_DIR=$T/early SAPTA_PROCESS=FakeBoard
make_root; touch "$SAPTA_DIR/go"
for i in $(seq 3000); do echo "/usr/lib/Made$i.dylib" > "$R/var/lib/dpkg/info/com.example.made$i.list"; done
sudo --preserve-env=SAPTA_DIR,SAPTA_PROCESS "$T/vaidyad" & sleep 1
PAUSE=0 board thrice 1
for _ in $(seq 60); do [ -e "$TI/Bad.dylib.vaidya" ] && break; sleep 0.5; done
sleep 4
tr '\n' ',' < "$SAPTA_DIR/loaded.txt"; echo
check "began too early: it had still loaded Bad" "[ \"\$(sed -n 4p '$SAPTA_DIR/loaded.txt')\" = 'with Bad' ]"
check "began too early: started once more, without Bad" "[ \"\$(wc -l < '$SAPTA_DIR/loaded.txt' | tr -d ' ')\" = 5 ] && [ \"\$(tail -1 '$SAPTA_DIR/loaded.txt')\" = 'without Bad' ]"
stop_all
sudo cat "$SAPTA_DIR/Vaidya.log" | tee "test-logs/vaidya-early.log"

# removed, or installed again, while it was off
export SAPTA_DIR=$T/gone SAPTA_PROCESS=FakeBoard
make_root; touch "$SAPTA_DIR/go"
for lib in Old Bad Cls; do sudo --preserve-env=SAPTA_DIR,SAPTA_PROCESS "$T/vaidyad" off $lib; done
rm "$R/var/lib/dpkg/info/com.example.bad.list"
echo new > "$TI/Cls.dylib"; filter MadeUpClass Classes > "$TI/Cls.plist"
board live
sudo --preserve-env=SAPTA_DIR,SAPTA_PROCESS "$T/vaidyad" & sleep 2
check "removed while it was off: its files are gone" "[ ! -e '$TI/Bad.dylib.vaidya' ] && [ ! -e '$TI/Bad.plist.vaidya' ] && [ ! -e '$TI/Bad.dylib' ]"
check "installed again while it was off: the new one stays" "[ \"\$(cat '$TI/Cls.dylib')\" = new ] && [ ! -e '$TI/Cls.dylib.vaidya' ]"
check "the one that is still installed waits" "[ -e '$TI/Old.dylib.vaidya' ] && [ ! -e '$TI/Old.dylib' ]"
notifyutil -p com.adarsh.vaidya/on; sleep 2.5
check "and only that one is turned on again" "[ -e '$TI/Old.dylib' ] && [ -e '$TI/Old.plist' ] && [ ! -e '$TI/Bad.dylib' ]"
stop_all
sudo cat "$SAPTA_DIR/Vaidya.log" | tee "test-logs/vaidya-gone.log"

# each start lasts 14 s, as on 1 December: the message has to wait for the SpringBoard that stays, or nobody would see it
export SAPTA_DIR=$T/slow SAPTA_PROCESS=FakeBoard
make_root; touch "$SAPTA_DIR/go"
sudo --preserve-env=SAPTA_DIR,SAPTA_PROCESS "$T/vaidyad" & sleep 1
board abort 14
for _ in $(seq 120); do [ -e "$TI/Bad.dylib.vaidya" ] && break; sleep 0.5; done
sleep 3
check "slow loop: Bad was turned off" "[ -e '$TI/Bad.dylib.vaidya' ]"
check "slow loop: the message is not sent into the void" "! sudo grep -q 'alert: ' '$SAPTA_DIR/Vaidya.log'"
sleep 13
check "slow loop: it comes when SpringBoard has been up for a while" "sudo grep -q 'alert: Bad Tweak is off' '$SAPTA_DIR/Vaidya.log'"
stop_all
sudo cat "$SAPTA_DIR/Vaidya.log" | tee "test-logs/vaidya-slow.log"

# killed by hand again and again: nothing happens
export SAPTA_DIR=$T/hand SAPTA_PROCESS=FakeBoard
make_root; touch "$SAPTA_DIR/go"
sudo --preserve-env=SAPTA_DIR,SAPTA_PROCESS "$T/vaidyad" & sleep 1
board live 2>/dev/null
sleep 1; printf '{"a": 1}\n\377\376 this is no text' > "$R/reports/JetsamEvent-2026-12-28-000000.ips"
for n in 1 2 3 4 5; do                                     # each time there is a new report, but about another SpringBoard
    sleep 1.2; printf '{}\n{ "pid" : 1, "parentPid" : 7 }\n' > "$R/reports/SpringBoard-$n.ips"; pkill -9 -x FakeBoard
done
for _ in $(seq 80); do [ "$(sudo grep -c 'it was stopped, no report' "$SAPTA_DIR/Vaidya.log")" = 5 ] && break; sleep 0.5; done
check "a report that cannot be read does no harm" "pgrep -x vaidyad > /dev/null && sudo grep -q 'it was stopped, no report' '$SAPTA_DIR/Vaidya.log'"
check "each of them was looked at" "[ \"\$(sudo grep -c 'it was stopped, no report' '$SAPTA_DIR/Vaidya.log')\" = 5 ]"
check "five resprings by hand: nothing is turned off" "[ -e '$TI/Bad.dylib' ] && [ ! -e '$R/var/mobile/.eksafemode' ]"
stop_all
sudo cat "$SAPTA_DIR/Vaidya.log" | tee "test-logs/vaidya-hand.log"
exit $failed
