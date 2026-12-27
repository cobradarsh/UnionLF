#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
T=$1/setu; mkdir -p "$T/home"
python3 -m venv "$T/venv" >/dev/null && "$T/venv/bin/pip" -q install cryptography
clang -Wall -Wextra -Werror -Wno-unused-parameter -Wno-deprecated-declarations -Wno-missing-field-initializers -fobjc-arc -fsanitize=address,undefined -g -O1 \
    -DKIT_NAME=Setu -DKIT_ID=setu -DKIT_VERSION=1.0.0 -framework Foundation -framework Security -o "$T/setud" \
    kit/Kit.m setu/main.m setu/SetuWire.m setu/SetuPaste.m setu/SetuShots.m
"$T/venv/bin/python" tests/test_setu.py "$T/setud" "$T/home" 2>&1 | tee test-logs/setu.log
exit "${PIPESTATUS[0]}"
