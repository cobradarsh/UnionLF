#!/bin/bash
# The tests that need no phone and no simulator: decisions, code finding, the loop breaker against a made-up SpringBoard, Setu against a Python peer.
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); mkdir -p test-logs
WARN=(-Wall -Wextra -Werror -Wno-unused-parameter -Wno-deprecated-declarations -Wno-missing-field-initializers)
OBJC=(-fobjc-arc -fsanitize=address,undefined -g -O1 -framework Foundation)
failed=0
run() { echo "== $1"; shift; "$@" || { failed=1; echo "FAILED: $*"; }; }
cc() { clang "${WARN[@]}" "$@" || { failed=1; echo "FAILED to compile: $*"; return 1; }; }      # the other tests run all the same

mkdir -p "$T/k" "$T/a"
cc "${OBJC[@]}" -DKIT_NAME=Kit -DKIT_ID=kit -o "$T/kit" tests/test_kit.m kit/Kit.m &&
run "Shared: the start-up guard" env SAPTA_DIR="$T/k" "$T/kit"
if [ -f prana/control ]; then
    cc -fsanitize=address,undefined -g -o "$T/prana" tests/test_prana.c prana/PranaLogic.c &&
    run "Prana: whole charges" "$T/prana"
fi
if [ -f mudra/control ]; then
    cc "${OBJC[@]}" -DKIT_NAME=Mudra -DKIT_ID=mudra -o "$T/mudra" tests/test_mudra.m mudra/MudraFind.m mudra/MudraStore.m kit/Kit.m -lsqlite3 &&
    run "Mudra: finding codes; Smriti: the history" env SAPTA_DIR="$T/m" "$T/mudra"
fi
if [ -f vaidya/control ]; then
    run "Vaidya: loops" bash tests/test_vaidya.sh "$T"
fi
if [ -f argala/control ]; then
    cc "${OBJC[@]}" -dynamiclib -DKIT_NAME=Argala -DKIT_ID=argala -o "$T/Argala.dylib" argala/Tweak.m argala/ArgalaLocks.m kit/Kit.m &&
    cc "${OBJC[@]}" -DKIT_NAME=Argala -DKIT_ID=argala -o "$T/argala" tests/test_argala.m argala/ArgalaLocks.m kit/Kit.m &&
    run "Argala: what Update All may update" env SAPTA_DIR="$T/a" "$T/argala" "$T/Argala.dylib"
fi
if [ -f dwarpal/control ]; then
    cc "${OBJC[@]}" -DKIT_NAME=Dwarpal -DKIT_ID=dwarpal -o "$T/dwarpal" tests/test_dwarpal.m dwarpal/DwarpalGate.m kit/Kit.m &&
    run "Dwarpal: who may ring" env SAPTA_DIR="$T/d" "$T/dwarpal"
fi
if [ -f setu/control ]; then
    run "Setu: against a Python peer" bash tests/test_setu.sh "$T"
fi
exit $failed
