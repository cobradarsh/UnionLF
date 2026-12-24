#!/bin/bash
# Builds, on a Mac:
#   out/Wingman.dylib       the library for the phone (arm64, iOS 16 and later), not signed: tools/ puts it into an app
#   out/dsym                its symbol names, to read a crash report with
#   out/sim/ChatLab.app     the made-up chat app with the same library, for the Simulator (test/run.sh)
#   out/sim-asan/...        the same two with every memory access checked
set -euo pipefail
cd "$(dirname "$0")"
ROOT=$(cd .. && pwd)
rm -rf out && mkdir -p out/dsym

VER=$(sed -n 's/^Version: *//p' ../control | tr -d '\r')
BUILD=$(sed -n 's/^#define WI_BUILD @"\(.*\)".*/\1/p' WIApp.h | tr -d '\r')
grep -q "kWPVersion = @\"$VER\"" ../WPSheet.m || { echo "control and WPSheet.m name different versions"; exit 1; }

# The tweak's own files, and what an app needs in the place of SpringBoard. Left out: Tweak.x, WPHost.m, WPFocus.m,
# WPScroll.m, WPSelfTest.m, WMSettings.m (SpringBoard's side) and stock/Shared/WAStore.m (WIStore.m stands in for it).
SRC="WPBubble.m WPCapture.m WPSheet.m WPLook.m WPStyle.m WMAPIClient.m WMPrompts.m WMApps.m WMOCR.m WMModels.m stock/Shared/WASettings.m
     inapp/WIApp.m inapp/WICapture.m inapp/WIPick.m inapp/WIHost.m inapp/WIStore.m"
FLAGS="-fobjc-arc -fvisibility=hidden -DWM_IN_APP=1 -I$ROOT -I$ROOT/inapp -I$ROOT/stock/Shared -Wno-deprecated-declarations -Wno-incomplete-implementation"
LIBS="-framework Foundation -framework UIKit -framework CoreGraphics -framework QuartzCore -framework Vision -framework Security"
NAME="@executable_path/Frameworks/Wingman.dylib"

compile() {   # sdk, target, folder for the objects, extra flags...  (one clang a core)
  local sdk=$1 target=$2 obj=$3; shift 3
  mkdir -p "$obj"
  for f in $SRC; do echo "$f"; done | xargs -P "$(sysctl -n hw.ncpu)" -I{} sh -c '
    f=$1; obj=$2; root=$3; sdk=$4; target=$5; shift 5
    xcrun --sdk "$sdk" clang -target "$target" "$@" -c "$root/$f" -o "$obj/$(basename "$f" .m).o" || { echo "did not compile: $f"; exit 255; }
  ' sh {} "$obj" "$ROOT" "$sdk" "$target" $FLAGS "$@"
}

echo "=== for the phone: Wingman $VER, build $BUILD ==="
compile iphoneos arm64-apple-ios16.0 build/phone -Os -g
xcrun --sdk iphoneos clang -target arm64-apple-ios16.0 -dynamiclib -fobjc-arc -g -Wl,-dead_strip -install_name "$NAME" \
  build/phone/*.o $LIBS -o out/Wingman.dylib
xcrun dsymutil out/Wingman.dylib -o out/dsym/Wingman.dylib.dSYM
xcrun strip -x -S out/Wingman.dylib
ls -la out/Wingman.dylib
lipo -info out/Wingman.dylib
xcrun otool -L out/Wingman.dylib | tail -n +2
OTHER=$(xcrun otool -L out/Wingman.dylib | tail -n +3 | grep -v "/System/Library/Frameworks/\|/usr/lib/" || true)
[ -z "$OTHER" ] || { echo "it wants a library no iPhone has: $OTHER"; exit 1; }
# the Keychain's calls must go through WIStore.m, not through pointers another tweak may have changed
if xcrun nm -u out/Wingman.dylib | grep SecItem; then echo "a Keychain call goes past WIStore.m"; exit 1; fi
if xcrun nm -gU out/Wingman.dylib | grep -v "^$"; then echo "NOTE: these names are exported"; fi
# what must not be in a library that goes into somebody's chat app: jailbreak folders it would write to
if strings -a out/Wingman.dylib | grep -n "/var/mobile/wingman"; then echo "it would write outside the app"; exit 1; fi

lab() {   # folder, extra flags...
  local out=$1; shift
  local app=$out/ChatLab.app
  mkdir -p "$app/Frameworks"
  local target; target="$(uname -m)-apple-ios16.0-simulator"
  compile iphonesimulator "$target" "build/$out" -Os -g "$@"
  xcrun --sdk iphonesimulator clang -target "$target" -dynamiclib -fobjc-arc "$@" -install_name "$NAME" "build/$out"/*.o $LIBS -o "$app/Frameworks/Wingman.dylib"
  # entitlements the way Xcode gives them to a Simulator app: two sections of the program
  local sect="-Wl,-sectcreate,__TEXT,__entitlements,test/lab.entitlements"
  if derq query -f xml -i test/lab.entitlements -o "build/lab.der" --raw 2>/dev/null; then sect="$sect -Wl,-sectcreate,__TEXT,__ents_der,build/lab.der"; fi
  xcrun --sdk iphonesimulator clang -target "$target" -fobjc-arc -g -Wall -Wno-deprecated-declarations "$@" $sect test/ChatLab.m \
    -framework UIKit -framework Foundation -framework CoreGraphics -framework QuartzCore -framework Security \
    -Wl,-rpath,@executable_path/Frameworks "$app/Frameworks/Wingman.dylib" -o "$app/ChatLab"
  cp test/Info.plist "$app/Info.plist"
  # a made-up signing profile: a property list in the middle of other bytes, five groups, one of them Wingman's
  { printf '\060\202\001\377<?not the one\000\001'; cat test/profile.plist; printf '\000\377\376 end'; } > "$app/embedded.mobileprovision"
  case " $* " in *sanitize=address*)
    local rt; rt=$(xcrun --sdk iphonesimulator clang "$@" -print-file-name=libclang_rt.asan_iossim_dynamic.dylib)
    [ -f "$rt" ] || rt="$(xcrun --sdk iphonesimulator clang -print-resource-dir)/lib/darwin/libclang_rt.asan_iossim_dynamic.dylib"
    cp "$rt" "$app/Frameworks/" ;;
  esac
  for d in "$app/Frameworks"/*.dylib; do codesign -f -s - "$d" 2>/dev/null; done
  codesign -f -s - "$app" 2>/dev/null
  echo "built $app"
}
echo "=== the made-up chat app, for the Simulator ==="
lab out/sim
lab out/sim-asan -fsanitize=address -fno-omit-frame-pointer
