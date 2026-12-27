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

filter() { printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Filter</key><dict><key>Bundles</key><array><string>%s</string></array></dict></dict></plist>' "$1"; }
make_root() {                                              # three packages and a loose file; Bad came last
    rm -rf "$SAPTA_DIR"; mkdir -p "$SAPTA_DIR"
    R=$SAPTA_DIR/root; TI=$R/usr/lib/TweakInject; mkdir -p "$TI" "$R/var/lib/dpkg/info" "$R/var/mobile" "$R/reports"
    : > "$R/var/lib/dpkg/status"
    local ago=0
    for p in Old:com.example.old:com.apple.springboard:900 Bad:com.example.bad:com.apple.springboard:30 App:com.example.app:net.whatsapp.WhatsApp:5 ElleKitPart:ellekit:com.apple.springboard:1; do
        IFS=: read -r lib pkg bundle ago <<< "$p"
        echo x > "$TI/$lib.dylib"; filter "$bundle" > "$TI/$lib.plist"
        printf '/.\n/Library/MobileSubstrate/DynamicLibraries\n/Library/MobileSubstrate/DynamicLibraries/%s.dylib\n' "$lib" > "$R/var/lib/dpkg/info/$pkg.list"
        touch -t "$(date -v-"${ago}"S +%Y%m%d%H%M.%S)" "$R/var/lib/dpkg/info/$pkg.list" "$TI/$lib.dylib" "$TI/$lib.plist"
        printf 'Package: %s\nName: %s Tweak\nVersion: 1\n\n' "$pkg" "$lib" >> "$R/var/lib/dpkg/status"
    done
}
board() { (while [ -e "$SAPTA_DIR/go" ]; do "$T/FakeBoard" "$TI" "$1"; sleep 0.3; done) 2>/dev/null & }
stop_all() { rm -f "$SAPTA_DIR/go"; sudo pkill -x FakeBoard; sudo pkill -x vaidyad; wait 2>/dev/null; sleep 0.5; }

for how in abort kill; do
    export SAPTA_DIR=$T/$how SAPTA_PROCESS=FakeBoard
    make_root; touch "$SAPTA_DIR/go"
    [ $how = kill ] && touch "$SAPTA_DIR/vaidya_test"       # a plain SIGKILL counts only with the marker
    echo "-- list"; "$T/vaidyad" list
    check "$how: the newest change that loads into SpringBoard is Bad" "'$T/vaidyad' list | head -1 | grep -q 'Bad Tweak'"
    check "$how: the loader itself is not in the list" "! '$T/vaidyad' list | grep -q ElleKitPart"
    sudo --preserve-env=SAPTA_DIR,SAPTA_PROCESS "$T/vaidyad" & sleep 1
    board $how
    for _ in $(seq 40); do [ -e "$TI/Bad.dylib.vaidya" ] && break; sleep 0.5; done
    sleep 4
    check "$how: Bad was turned off" "[ -e '$TI/Bad.dylib.vaidya' ] && [ -e '$TI/Bad.plist.vaidya' ] && [ ! -e '$TI/Bad.dylib' ]"
    check "$how: the others were left alone" "[ -e '$TI/Old.dylib' ] && [ -e '$TI/App.dylib' ] && [ -e '$TI/ElleKitPart.dylib' ]"
    A=$(pgrep -x FakeBoard | head -1); sleep 4; B=$(pgrep -x FakeBoard | head -1)
    check "$how: SpringBoard stays up now ($A)" "[ -n '$A' ] && [ '$A' = '$B' ]"
    check "$how: no safe mode" "[ ! -e '$R/var/mobile/.eksafemode' ]"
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
check "wrong suspect: Newer was turned off first" "[ -e '$TI/Newer.dylib.vaidya' ]"
check "wrong suspect: then safe mode" "[ -e '$R/var/mobile/.eksafemode' ]"
check "wrong suspect: Bad is still there" "[ -e '$TI/Bad.dylib' ]"
stop_all
sudo cat "$SAPTA_DIR/Vaidya.log" | tee "test-logs/vaidya-safe.log"

# killed by hand again and again: nothing happens
export SAPTA_DIR=$T/hand SAPTA_PROCESS=FakeBoard
make_root; touch "$SAPTA_DIR/go"
sudo --preserve-env=SAPTA_DIR,SAPTA_PROCESS "$T/vaidyad" & sleep 1
board live 2>/dev/null
for _ in 1 2 3 4 5; do sleep 1.2; pkill -9 -x FakeBoard; done
sleep 7
check "five resprings by hand: nothing is turned off" "[ -e '$TI/Bad.dylib' ] && [ ! -e '$R/var/mobile/.eksafemode' ]"
stop_all
sudo cat "$SAPTA_DIR/Vaidya.log" | tee "test-logs/vaidya-hand.log"
exit $failed
