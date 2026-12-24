#!/bin/bash
# Builds EncoreGaps16.dylib: build_gaps.sh <iOS 16.5 SDK> <output file>
# Compiled with Xcode's SDK, which has the newer types, but linked against iOS 16.5 and EncoreApps16: anything else that iOS 16 lacks
# stops the build.
set -euo pipefail
sdk=$1; out=$2; root=$(cd "$(dirname "$0")/.." && pwd); work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

# TypeNames.cpp is built from the open source of the Swift 6.4.2 runtime: its headers and its demangler (about 6 MB).
swift=$work/swift
git clone -q --depth 1 --branch swift-6.4.2-RELEASE --filter=blob:none --sparse https://github.com/swiftlang/swift "$swift" 2>/dev/null
[ "$(git -C "$swift" rev-parse HEAD)" = 83eb12448e4323abbf81b0153dced2faff02d22f ] || { echo "not the expected Swift source" >&2; exit 1; }
git -C "$swift" sparse-checkout set --no-cone /stdlib/public/runtime/ /stdlib/public/SwiftShims/ /stdlib/public/LLVMSupport/ /stdlib/include/ \
    /include/swift/{ABI,Runtime,Basic,Demangling,Threading,RemoteInspection}/ /lib/Demangling/ '/include/swift/*.h' '/include/swift/*.def' \
    /include/swift/AST/{Ownership.h,ReferenceStorage.def,LayoutConstraintKind.h,RequirementKind.h}
# iOS 16's swift_retain and swift_release change more registers than callers built from these headers expect.
perl -0pi -e 's/#define SWIFT_REFCOUNT_CC SWIFT_CC_PreserveMost\n#define SWIFT_REFCOUNT_CC_PRESERVEMOST 1\n/#define SWIFT_REFCOUNT_CC\n/ or die "unexpected Config.h"' \
    "$swift/include/swift/Runtime/Config.h"
names=("$root/gaps/TypeNames.cpp" "$swift"/stdlib/public/LLVMSupport/{SmallVector,ErrorHandling}.cpp
    "$swift"/lib/Demangling/{Demangler,ManglingUtils,Punycode,Remangler,OldRemangler,NodeDumper,NodePrinter,DemanglingErrorHandling,CrashReporter}.cpp)
mkdir "$work/names"
printf '%s\n' "${names[@]}" | xargs -P "$(sysctl -n hw.ncpu)" -I{} sh -c 'source=$1; shift; "$@" "$source" -o "$0/names/$(basename "$source" .cpp).o"' "$work" {} \
    xcrun clang++ -std=c++17 -O2 -fno-exceptions -fno-rtti -fvisibility=hidden -fvisibility-inlines-hidden -target arm64-apple-ios16.0 -isysroot "$sdk" \
    -DNDEBUG -DSWIFT_INLINE_NAMESPACE=__encore -DSWIFT_RUNTIME_STDLIB_INTERNAL -DSWIFT_TARGET_LIBRARY_NAME=swiftRuntimeCore -D__SWIFT_CURRENT_DYLIB=swiftCore \
    -I "$root/gaps" -I "$swift/include" -I "$swift/stdlib/public/SwiftShims" -I "$swift/stdlib/public/runtime" -I "$swift/stdlib/include" -w -c

compile() {     # <module> <module name in its symbols> <source> <options>
    xcrun -sdk iphoneos swiftc -O -wmo -parse-as-library -enable-library-evolution -target arm64-apple-ios16.0 -runtime-compatibility-version none \
        -Xfrontend -disable-availability-checking -I "$work" -module-name "$1" -Xfrontend -module-abi-name -Xfrontend "$2" "$root/gaps/$3" "${@:4}"
}
compile EncoreViews EncoreViews EncoreViews.swift -emit-module -emit-module-path "$work/EncoreViews.swiftmodule"
compile EncoreGaps16 EncoreGaps16 Functions.swift -emit-object -o "$work/functions.o"
compile EncoreTranslationTask _Translation_SwiftUI TranslationTask.swift -emit-object -o "$work/translation.o"
compile EncoreLiftHoverEffect SwiftUI LiftHoverEffect.swift -emit-object -o "$work/lift.o"
# The objects name every Swift library of Xcode's SDK to have it linked. Nothing uses those that iOS 16 does not have.
echo .data > "$work/markers.s"
nm -gju "$work"/{functions,translation,lift}.o | grep '^__swift_FORCE_LOAD_' | sort -u | while read -r name; do
    [ -e "$sdk/usr/lib/swift/lib${name#__swift_FORCE_LOAD_\$_}.tbd" ] || printf '.private_extern %s\n%s: .quad 0\n' "$name" "$name"
done >> "$work/markers.s"
xcrun clang -target arm64-apple-ios16.0 -c "$work/markers.s" -o "$work/markers.o"
# Apps know the effect's conformance under the name it has when the protocol is SwiftUI's too.
conformance=$(nm -gjU "$work/lift.o" | grep 'LiftHoverEffect.*Mc$')

{ printf -- "--- !tapi-tbd\ntbd-version: 4\ntargets: [ arm64-ios ]\ninstall-name: '@loader_path/EncoreApps16.dylib'\nexports:\n  - targets: [ arm64-ios ]\n    symbols: [ "
  nm -gjU "$root/prebuilt/EncoreApps16.dylib" | grep -E '^_(\$s|swift_allocate(Metadata|WitnessTable)Pack$)' | sed "s/.*/'&'/" | paste -sd, -
  printf "]\n...\n"; } > "$work/EncoreApps16.tbd"
xcrun clang -arch arm64 -isysroot "$sdk" -miphoneos-version-min=16.0 -dynamiclib -install_name @loader_path/EncoreGaps16.dylib -L"$sdk/usr/lib/swift" \
    "$work"/{functions,translation,lift,markers}.o "$work"/names/*.o -lswiftCore -lobjc -lc++ -framework Foundation -framework CoreGraphics -framework UIKit -framework SwiftUI "$work/EncoreApps16.tbd" \
    -Wl,-dead_strip -Wl,-unexported_symbol,'__Z*' -Wl,-alias,"$conformance",'_$s7SwiftUI15LiftHoverEffectVAA06CustomdE0AAMc' -o "$out"
