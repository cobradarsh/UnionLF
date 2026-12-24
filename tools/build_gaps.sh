#!/bin/bash
# Builds EncoreGaps16.dylib: build_gaps.sh <iOS 16.5 SDK> <output file>
# Compiled with Xcode's SDK, which has the newer types, but linked against iOS 16.5 and EncoreApps16: anything else that iOS 16 lacks
# stops the build.
set -euo pipefail
sdk=$1; out=$2; root=$(cd "$(dirname "$0")/.." && pwd); work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
xcode=$(xcrun --sdk iphoneos --show-sdk-path); mkdir "$work"/{names,logs,objects}; jobs=(); failed=

start() {       # <name> <command ...>: next to the others; what it prints is shown when all have finished
    local name=$1; shift
    "$@" > "$work/logs/$name" 2>&1 & jobs+=("$! $name")
}
finish() {
    for job in "${jobs[@]}"; do
        wait "${job% *}" || { failed=1; echo "--- ${job#* } failed"; }
        cat "$work/logs/${job#* }"
    done
    jobs=(); [ -z "$failed" ]
}

# TypeNames.cpp is built from the open source of the Swift 6.4.2 runtime: its headers and its demangler (about 6 MB).
type_names() {
    set -e
    local swift=$work/swift
    git clone -q --depth 1 --branch swift-6.4.2-RELEASE --filter=blob:none --sparse https://github.com/swiftlang/swift "$swift" 2>/dev/null
    [ "$(git -C "$swift" rev-parse HEAD)" = 83eb12448e4323abbf81b0153dced2faff02d22f ] || { echo "not the expected Swift source" >&2; return 1; }
    git -C "$swift" sparse-checkout set --no-cone /stdlib/public/runtime/ /stdlib/public/SwiftShims/ /stdlib/public/LLVMSupport/ /stdlib/include/ \
        /include/swift/{ABI,Runtime,Basic,Demangling,Threading,RemoteInspection}/ /lib/Demangling/ '/include/swift/*.h' '/include/swift/*.def' \
        /include/swift/AST/{Ownership.h,ReferenceStorage.def,LayoutConstraintKind.h,RequirementKind.h}
    # iOS 16's swift_retain and swift_release change more registers than callers built from these headers expect.
    perl -0pi -e 's/#define SWIFT_REFCOUNT_CC SWIFT_CC_PreserveMost\n#define SWIFT_REFCOUNT_CC_PRESERVEMOST 1\n/#define SWIFT_REFCOUNT_CC\n/ or die "unexpected Config.h"' \
        "$swift/include/swift/Runtime/Config.h"
    local names
    names=("$root/gaps/TypeNames.cpp" "$swift"/stdlib/public/LLVMSupport/{SmallVector,ErrorHandling}.cpp
        "$swift"/lib/Demangling/{Demangler,ManglingUtils,Punycode,Remangler,OldRemangler,NodeDumper,NodePrinter,DemanglingErrorHandling,CrashReporter}.cpp)
    printf '%s\n' "${names[@]}" | xargs -n 1 -P "$(sysctl -n hw.ncpu)" sh -c 'for source; do :; done; "$@" -o "$0/names/$(basename "$source" .cpp).o"' "$work" \
        xcrun clang++ -std=c++17 -O2 -fno-exceptions -fno-rtti -fvisibility=hidden -fvisibility-inlines-hidden -target arm64-apple-ios16.0 -isysroot "$sdk" \
        -DNDEBUG -DSWIFT_INLINE_NAMESPACE=__encore -DSWIFT_RUNTIME_STDLIB_INTERNAL -DSWIFT_TARGET_LIBRARY_NAME=swiftRuntimeCore -D__SWIFT_CURRENT_DYLIB=swiftCore \
        -I "$root/gaps" -I "$swift/include" -I "$swift/stdlib/public/SwiftShims" -I "$swift/stdlib/public/runtime" -I "$swift/stdlib/include" -w -c
}

compile() {     # <module> <module name in its symbols> <sources and options>
    xcrun -sdk iphoneos swiftc -O -wmo -parse-as-library -enable-library-evolution -target arm64-apple-ios16.0 -runtime-compatibility-version none \
        -Xfrontend -disable-availability-checking -suppress-warnings -I "$work" -module-name "$1" -Xfrontend -module-abi-name -Xfrontend "$2" "${@:3}"
}

start TypeNames type_names
for source in "$root"/gaps/{Constants,Exceptions,JavaScript,Runtime}.c "$root"/gaps/*.m; do
    name=$(basename "${source%.*}"); arc=; [ "${source##*.}" = c ] || arc=-fobjc-arc
    start "$name" xcrun clang -target arm64-apple-ios16.0 -isysroot "$sdk" -O2 -Wall -Werror $arc -c "$source" -o "$work/objects/$name.o"
done
# stubs: what the modules need to know of EncoreApps16's own modules. Nothing of it goes into the library.
for source in "$root"/gaps/stubs/*.swift; do
    name=$(basename "$source" .swift)
    compile "$name" "${name%Stub}" "$source" -emit-module -emit-module-path "$work/$name.swiftmodule"
done
start Functions compile EncoreGaps16 EncoreGaps16 "$root/gaps/Functions.swift" -emit-object -o "$work/objects/Functions.o"
# modules: what is missing in the framework that the folder is named after. While it is compiled, the module is called Encore<name> in
# symbols, or the compiler would take our functions for Xcode's. tools/link_names.py gives them Apple's names, tools/module_names.py the module.
# NewerUI is not one of Apple's: its types stay beside those of iOS 16's SwiftUI (names.OWN_TYPES).
module() {      # <folder>: "Charts+Content" is a part of Charts that cannot be compiled with the rest, because it needs a stub of Charts
    local extra name=${1/+/_} symbols=Encore${1%%+*}
    [ "$1" != NewerUI ] || symbols=$1
    extra=(); [ "$1" != Swift ] || extra=(-Xfrontend -enable-builtin-module)
    compile "Encore_$name" "$symbols" "$root/gaps/modules/$1"/*.swift -emit-module -emit-module-path "$work/Encore_$name.swiftmodule" -emit-object -o "$work/objects/$name.o" \
        ${extra[@]+"${extra[@]}"}
}
first=(Foundation Symbols)       # others use these
for name in "${first[@]}"; do start "$name" module "$name"; done
finish || :                      # the last one stops the build: so all errors are shown together
for name in $(ls "$root/gaps/modules"); do [ -e "$work/objects/$name.o" ] || start "$name" module "$name"; done
finish

# The objects name every Swift library of Xcode's SDK to have it linked. Nothing uses those that iOS 16 does not have.
echo .data > "$work/markers.s"
nm -gju "$work"/objects/*.o | grep '^__swift_FORCE_LOAD_' | sort -u | while read -r name; do
    [ -e "$sdk/usr/lib/swift/lib${name#__swift_FORCE_LOAD_\$_}.tbd" ] || printf '.private_extern %s\n%s: .quad 0\n' "$name" "$name"
done >> "$work/markers.s"
xcrun clang -target arm64-apple-ios16.0 -c "$work/markers.s" -o "$work/markers.o"

frameworks=(); for name in Accelerate Foundation CoreGraphics CoreImage CoreVideo JavaScriptCore QuartzCore SwiftUI UIKit Vision; do frameworks+=(-framework $name); done
python3 "$root/tools/link_names.py" "$xcode" "$sdk" "$work" "$work"/objects/*.o "$work"/names/TypeNames.o
xcrun clang -target arm64-apple-ios16.0 -isysroot "$sdk" -O2 -Wall -Werror -I "$work" -c "$root/gaps/WitnessTables.c" -o "$work/tables.o"
xcrun clang -arch arm64 -isysroot "$sdk" -miphoneos-version-min=16.0 -dynamiclib -install_name @loader_path/EncoreGaps16.dylib -L"$sdk/usr/lib/swift" \
    "$work"/objects/*.o "$work"/{markers,tables}.o "$work"/names/*.o -lswift{Core,Network,UIKit,CoreGraphics,HealthKit,PhotosUI} -lobjc -lc++ -lc++abi -licucore "${frameworks[@]}" \
    "$work/EncoreApps16.tbd" -weak_library "$work/Newer.tbd" -Wl,-dead_strip -Wl,-exported_symbols_list,"$work/exports.txt" -Wl,-alias_list,"$work/aliases.txt" -o "$out"
python3 "$root/tools/module_names.py" "$out"
xcrun --sdk macosx clang++ -std=c++20 -O1 -Wall -Werror "$root"/{tools/adapt_variadic,patcher/variadic}.cpp -o "$work/adapt_variadic" && "$work/adapt_variadic" "$out"
