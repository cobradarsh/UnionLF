#!/usr/bin/env python3
"""Reads one app's notification log the way Settings does: a second reader of the format.

The log is <folder>/<bundle id>.jsonl, a line of JSON per notification, newest last, plus lines
that change earlier ones ({"u": [ids], "f": {fields}, "h": only-if-still-held}). The file
Shani 1.0.0 kept (<bundle id>.plist) is read first when it is still there. See ShaniStore.m.

usage: notelog.py <log folder> <bundle id> [--count]
       prints every line (time, what happened to it, title), or with --count only
       "<lines> line(s), fates <fate>x<how many>,…"
"""
import json
import os
import plistlib
import sys
import time

NAMES = {0: "shown at once", 1: "HELD", 2: "held, then shown", 3: "held, log only", 4: "held, taken back",
         5: "Shani tapped here", 6: "critical"}


def replay(folder, bundle):
    rows, by_id = [], {}

    def add(raw):
        row = {k: v for k, v in raw.items() if isinstance(v, (str, int, float))}
        rows.append(row)
        if isinstance(row.get("id"), str):
            by_id.setdefault(row["id"], []).append(row)

    old = os.path.join(folder, bundle + ".plist")
    if os.path.exists(old):
        try:
            for item in plistlib.load(open(old, "rb")):
                if isinstance(item, dict):
                    add(item)
        except Exception as exc:  # noqa: BLE001
            print("  (the 1.0.0 file does not read: %s)" % exc)
    new = os.path.join(folder, bundle + ".jsonl")
    if os.path.exists(new):
        for raw in open(new, "rb").read().split(b"\n"):
            if not raw:
                continue
            try:
                obj = json.loads(raw.decode("utf-8"))
            except Exception:  # noqa: BLE001
                continue
            if not isinstance(obj, dict):
                continue
            if isinstance(obj.get("u"), list):
                fields = obj.get("f") if isinstance(obj.get("f"), dict) else {}
                for ident in obj["u"]:
                    for row in by_id.get(ident, []):
                        if obj.get("h") and row.get("st") != 1:
                            continue
                        row.update(fields)
                        if "due" not in fields:
                            row.pop("due", None)
            elif isinstance(obj.get("id"), str):
                add(obj)
    return rows


def main():
    folder, bundle = sys.argv[1], sys.argv[2]
    rows = replay(folder, bundle)
    if "--count" in sys.argv:
        fates = {}
        for r in rows:
            fates[r.get("st")] = fates.get(r.get("st"), 0) + 1
        print("%d line(s), fates %s" % (len(rows), ",".join("%sx%d" % (k, fates[k]) for k in sorted(fates, key=str))))
        return
    if not rows:
        print("  (no log for %s)" % bundle)
    for r in rows:
        print("  %s  %-18s %s" % (time.strftime("%H:%M:%S", time.localtime(r.get("t", 0))), NAMES.get(r.get("st"), r.get("st")), r.get("title", "")))


if __name__ == "__main__":
    main()
