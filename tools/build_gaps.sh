#!/bin/bash
# Builds EncoreGaps16.dylib: build_gaps.sh <iOS 16.5 SDK> <output file>
# Compiled with Xcode's SDK, which has the newer types, but linked against iOS 16.5 and EncoreApps16: anything else that iOS 16 lacks
# stops the build.
set -euo pipefail
sdk=$1; out=$2; root=$(cd "$(dirname "$0")/.." && pwd); work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

compile() {     # <module> <module name in its symbols> <source> <options>
    xcrun -sdk iphoneos swiftc -O -wmo -parse-as-library -enable-library-evolution -target arm64-apple-ios16.0 -runtime-compatibility-version none \
        -Xfrontend -disable-availability-checking -I "$work" -module-name "$1" -Xfrontend -module-abi-name -Xfrontend "$2" "$root/gaps/$3" "${@:4}"
}
compile EncoreViews EncoreViews EncoreViews.swift -emit-module -emit-module-path "$work/EncoreViews.swiftmodule"
compile EncoreGaps16 EncoreGaps16 Functions.swift -emit-object -o "$work/functions.o"
compile EncoreTranslationTask _Translation_SwiftUI TranslationTask.swift -emit-object -o "$work/translation.o"
compile EncoreLiftHoverEffect SwiftUI LiftHoverEffect.swift -emit-object -o "$work/lift.o"
# Apps know the effect's conformance under the name it has when the protocol is SwiftUI's too.
conformance=$(nm -gjU "$work/lift.o" | grep 'LiftHoverEffect.*Mc$')

{ printf -- "--- !tapi-tbd\ntbd-version: 4\ntargets: [ arm64-ios ]\ninstall-name: '@loader_path/EncoreApps16.dylib'\nexports:\n  - targets: [ arm64-ios ]\n    symbols: [ "
  nm -gjU "$root/prebuilt/EncoreApps16.dylib" | grep '^_\$s' | sed "s/.*/'&'/" | paste -sd, -
  printf "]\n...\n"; } > "$work/EncoreApps16.tbd"
xcrun clang -arch arm64 -isysroot "$sdk" -miphoneos-version-min=16.0 -dynamiclib -install_name @loader_path/EncoreGaps16.dylib -L"$sdk/usr/lib/swift" \
    "$work"/{functions,translation,lift}.o -lswiftCore -framework Foundation -framework CoreGraphics -framework UIKit -framework SwiftUI "$work/EncoreApps16.tbd" \
    -Wl,-alias,"$conformance",'_$s7SwiftUI15LiftHoverEffectVAA06CustomdE0AAMc' -o "$out"
