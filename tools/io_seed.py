#!/usr/bin/env python3
"""Puts Shani's files into the shape they have on the phone they were measured on, for tools/io_bench.sh.

On 2026-12-01 that phone had: state.plist 43 KB for 12 apps, and 12 log files, the busiest app's
152 KB (its 300 lines), the others 2 to 53 KB. This writes files of that shape, in the form
Shani 1.0.0 wrote them (XML property lists), for one test app that is being silenced and eleven
made-up bundle ids. Shani 1.0.1 reads the same files: it is what an update from 1.0.0 finds.

usage: io_seed.py <folder that SHANI_DIR names> <bundle id of the test app> [lines in its log]
prints the bundle ids, for the test to put on Shani's list
"""
import os
import plistlib
import sys
import time
import uuid

run = sys.argv[1]
probe = sys.argv[2]
lines = int(sys.argv[3]) if len(sys.argv) > 3 else 300
others = ["com.example.shani.app%02d" % i for i in range(1, 12)]
now = time.time()

WORDS = ("Your order has been shipped and will reach you by tomorrow evening. Track it in the app. "
         "Flat 50 back on your next recharge, today only. Rs.240 was debited from your account ending 1234. "
         "Your table for two is confirmed for 8 pm. The delivery partner is two minutes away. ")


def text(n):
    return (WORDS * (n // len(WORDS) + 1))[:n]


def entries(count, body):
    rows = []
    for i in range(count):
        t = now - (count - i) * 600
        rows.append({"t": t, "id": str(uuid.uuid4()).upper(), "title": text(28 + i % 9), "sub": "",
                     "msg": text(body + (i * 37) % 120), "st": 2, "rel": t + 3600})
    return rows


os.makedirs(os.path.join(run, "Shani", "log"), exist_ok=True)
sizes = {}


def put(bundle, rows):
    path = os.path.join(run, "Shani", "log", bundle + ".plist")
    with open(path, "wb") as f:
        plistlib.dump(rows, f, sort_keys=False)
    sizes[bundle] = os.path.getsize(path)
    stale = os.path.join(run, "Shani", "log", bundle + ".jsonl")
    if os.path.exists(stale):
        os.remove(stale)


put(probe, entries(lines, 75))                     # about 150 KB for 300 lines
for i, bundle in enumerate(others):
    put(bundle, entries(8 + i * 9, 110))           # 4 to 50 KB

apps = {}
for i, bundle in enumerate([probe] + others):
    seen = 400 if bundle == probe else 26
    apps[bundle] = {
        "since": now - 3 * 86400,
        "passedTo": now - 3600,                     # what came up to an hour ago is not Shani's business any more
        "until": now + 10 * 3600 if bundle == probe else 0.0,      # the test app's hold is open
        "seen": [str(uuid.uuid4()).upper() for _ in range(seen)],
        "held": 0,
    }
state = os.path.join(run, "Shani", "state.plist")
with open(state, "wb") as f:
    plistlib.dump({"v": 1, "saved": now, "apps": apps}, f, sort_keys=False)

sys.stderr.write("seeded: state.plist %d bytes; log of %s %d bytes (%d lines); 11 more logs, %d to %d bytes\n" % (
    os.path.getsize(state), probe, sizes[probe], lines, min(sizes[b] for b in others), max(sizes[b] for b in others)))
print(" ".join([probe] + others))
