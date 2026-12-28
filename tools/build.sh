#!/bin/bash
# build.sh <iOS SDK> <output folder> [syntax]: every program, library and Settings page of the packages that have a control file.
# With `syntax` nothing is written: only the compiler's checks (any clang, also on Linux).
set -euo pipefail
cd "$(dirname "$0")/.."
SDK=$1 OUT=$2 MODE=${3:-build}
mkdir -p "$OUT"
WARN=(-Wall -Wextra -Werror -Wno-unused-parameter -Wno-deprecated-declarations -Wno-missing-field-initializers)
FLAGS=(-isysroot "$SDK" -O2 -fobjc-arc -fvisibility=hidden "${WARN[@]}")
PRIVATE=(-F "$SDK/System/Library/PrivateFrameworks")

version() { sed -n 's/^Version: //p' "$1/control"; }
kit() { echo "-DKIT_NAME=$1" "-DKIT_ID=$2" "-DKIT_VERSION=$(version "$2")"; }

cc() {                                                    # cc <archs> <output> <arguments…>
    local archs=$1 out=$2 a; shift 2
    if [ "$MODE" = syntax ]; then
        local files=() rest=()
        while [ $# -gt 0 ]; do
            case "$1" in
                *.m|*.c) files+=("$1") ;;
                -framework|-weak_framework|-install_name) shift ;;
                -dynamiclib|-l*) ;;
                *) rest+=("$1") ;;
            esac
            shift
        done
        for a in "${files[@]}"; do
            echo "  $a ($out)"
            clang -fsyntax-only -target arm64-apple-ios16.0 "${FLAGS[@]}" "${PRIVATE[@]}" "${rest[@]}" "$a"
        done
        return
    fi
    local list=(); for a in $archs; do list+=(-arch "$a"); done
    clang "${list[@]}" -miphoneos-version-min=16.0 "${FLAGS[@]}" "${PRIVATE[@]}" -Wl,-dead_strip_dylibs "$@" -o "$OUT/$out"
    strip -x "$OUT/$out"
}
program() { local out=$1; shift; cc arm64 "$out" "$@"; }                                        # its entitlements: sign()
library() { local out=$1; shift; cc "arm64 arm64e" "$out.dylib" -dynamiclib -install_name "/Library/MobileSubstrate/DynamicLibraries/$out.dylib" "$@"; }
page() {                                                  # page <Name> <id> [more sources]
    local name=$1 id=$2; shift 2
    cc "arm64 arm64e" "${name}Settings" -dynamiclib -install_name "/Library/PreferenceBundles/${name}Settings.bundle/${name}Settings" \
        $(kit "$name" "$id") kit/KitSettings.m kit/Kit.m "$@" -framework Foundation -framework UIKit -framework Preferences
}
sign() {                                                  # sign <file> [entitlements]
    [ "$MODE" = syntax ] && return 0
    if [ $# -gt 1 ]; then ldid "-S$2" "$OUT/$1"; else ldid -S "$OUT/$1"; fi
}
have() { [ -f "$1/control" ]; }

if have prana; then
    program pranad $(kit Prana prana) kit/Kit.m prana/main.m prana/PranaLogic.c -framework Foundation -framework IOKit
    sign pranad prana/entitlements.plist
    page Prana prana; sign PranaSettings
fi

if have mudra; then
    library Mudra $(kit Mudra mudra) kit/Kit.m kit/KitPill.m kit/KitNotes.m mudra/Tweak.m mudra/MudraFind.m mudra/MudraIOS.m mudra/MudraStore.m \
        -framework Foundation -framework UIKit -framework QuartzCore -framework CoreGraphics -lsqlite3
    sign Mudra.dylib
    page Mudra mudra; sign MudraSettings
    [ "$MODE" = syntax ] || mkdir -p "$OUT/Smriti.app"
    program Smriti.app/Smriti $(kit Mudra mudra) kit/Kit.m mudra/app/Smriti.m mudra/MudraStore.m \
        -framework Foundation -framework UIKit -framework QuartzCore -framework CoreGraphics -framework LocalAuthentication -lsqlite3
    sign Smriti.app/Smriti mudra/app/entitlements.plist
    [ "$MODE" = syntax ] || cp mudra/app/Info.plist mudra/app/*.png "$OUT/Smriti.app/"
fi

if have vaidya; then
    program vaidyad $(kit Vaidya vaidya) kit/Kit.m vaidya/main.m vaidya/VaidyaLogic.c vaidya/VaidyaPick.m -framework Foundation
    sign vaidyad vaidya/entitlements.plist
    page Vaidya vaidya; sign VaidyaSettings
fi

if have argala; then
    library Argala $(kit Argala argala) kit/Kit.m argala/Tweak.m argala/ArgalaLocks.m -framework Foundation
    sign Argala.dylib
    page Argala argala argala/ArgalaApps.m argala/ArgalaLocks.m; sign ArgalaSettings
fi

if have dwarpal; then
    library Dwarpal $(kit Dwarpal dwarpal) kit/Kit.m kit/KitPill.m kit/KitNotes.m dwarpal/Tweak.m dwarpal/DwarpalGate.m \
        -framework Foundation -weak_framework Contacts -framework UIKit -framework QuartzCore -framework CoreGraphics
    sign Dwarpal.dylib
    page Dwarpal dwarpal; sign DwarpalSettings
fi

if have setu; then
    program setud $(kit Setu setu) kit/Kit.m setu/main.m setu/SetuWire.m setu/SetuPaste.m setu/SetuShots.m -framework Foundation -framework UIKit \
        -framework ImageIO -framework CoreGraphics -framework Security
    sign setud setu/entitlements.plist
    page Setu setu; sign SetuSettings
fi

# for the tests on the phone, in no package
[ "$MODE" = syntax ] || mkdir -p "$OUT/phone"
program phone/tell tools/phone/tell.m -framework Foundation -framework UIKit -framework IOKit
sign phone/tell setu/entitlements.plist
cc "arm64 arm64e" phone/LoopTest.dylib -dynamiclib -install_name /Library/MobileSubstrate/DynamicLibraries/LoopTest.dylib tools/phone/LoopTest.m -framework Foundation
sign phone/LoopTest.dylib

if [ "$MODE" != syntax ]; then
    shopt -s nullglob
    for f in "$OUT"/*.dylib "$OUT"/*Settings; do python3 tools/verify_dylib.py "$f"; done
fi
echo "done"
