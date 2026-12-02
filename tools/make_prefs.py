#!/usr/bin/env python3
"""Build Noir Scroll's Settings page (a plist, no compiled code) and its icon.

Every control posts com.adarsh.noirscroll/prefs; each app reads the file again at once, so
nothing has to be restarted.

Usage:  python3 tools/make_prefs.py layout/Library/PreferenceLoader/Preferences
        python3 tools/make_prefs.py --icons layout/Library/PreferenceLoader/Preferences
        (the second form also draws NoirScroll.png / @2x / @3x and art/noirscroll-icon.png; it
         needs Pillow, so it is run on the PC and the pictures are committed. CI only checks the plist.)
        python3 tools/make_prefs.py --dump <folder>
"""

import os
import plistlib
import sys

D = "com.adarsh.noirscroll"
NOTE = "com.adarsh.noirscroll/prefs"
VERSION = "1.0.0"

args = [a for a in sys.argv[1:] if not a.startswith("--")]
OUT = args[0] if args else "layout/Library/PreferenceLoader/Preferences"


def group(label=None, footer=None):
    g = {"cell": "PSGroupCell"}
    if label:
        g["label"] = label
    if footer:
        g["footerText"] = footer
    return g


def switch(key, label, default):
    return {"cell": "PSSwitchCell", "defaults": D, "key": key, "label": label,
            "default": default, "PostNotification": NOTE}


def choice(key, label, default, options):
    return {"cell": "PSLinkListCell", "detail": "PSListItemsController", "defaults": D, "key": key,
            "label": label, "default": default, "PostNotification": NOTE,
            "validValues": [v for v, _ in options], "validTitles": [t for _, t in options]}


items = [
    group(None,
          "Noir Scroll draws the scroll bars of every app in Miso Noir's gold.\n\n"
          "Gold Ramp runs the theme's gold from light to deep along the bar, as on the "
          "HyperTrade edge tab and the Noir icons. Solid Gold is one even gold.\n\n"
          "A change shows on the next scroll; no respring is needed."),
    switch("enabled", "Noir Scroll", True),

    group("Look"),
    choice("look", "Style", 0, [(0, "Gold Ramp"), (1, "Solid Gold")]),
    choice("strength", "Strength", 1.0, [(1.0, "Full"), (0.8, "Soft"), (0.55, "Subtle")]),

    group(None, "Noir Scroll " + VERSION),
]

page = {
    "entry": {"cell": "PSLinkCell", "label": "Noir Scroll", "icon": "NoirScroll.png"},
    "title": "Noir Scroll",
    "items": items,
}

os.makedirs(OUT, exist_ok=True)
path = os.path.join(OUT, "NoirScroll.plist")
with open(path, "wb") as f:
    plistlib.dump(page, f)
with open(path, "rb") as f:
    plistlib.load(f)                               # prove it parses
print(f"  NoirScroll.plist   {os.path.getsize(path):6d} bytes  OK  ({len(items)} rows)")

if "--dump" in sys.argv:
    with open(path, "rb") as f:
        made = plistlib.load(f)
    print(f"entry in Settings: \"{made['entry']['label']}\" (cell {made['entry']['cell']}, icon {made['entry']['icon']})")
    for row in made["items"]:
        kind = row["cell"]
        if kind == "PSGroupCell":
            print(f"  -- {row.get('label', '')}")
            continue
        extra = ""
        if "validTitles" in row:
            extra += " [" + " | ".join(str(t) for t in row["validTitles"]) + "]"
        print(f"     {kind:15s} {row.get('label', ''):14s} key {row.get('key', '-'):10s} default {row.get('default')!r}{extra}")

if "--icons" in sys.argv:
    from PIL import Image, ImageDraw  # only needed for the pictures

    RAMP = [(0.0, (0xFF, 0xF8, 0xE6)), (0.30, (0xEF, 0xD4, 0x9A)), (0.62, (0xCD, 0xA5, 0x60)), (1.0, (0xA2, 0x7A, 0x3A))]

    def gold(t):
        for (t0, c0), (t1, c1) in zip(RAMP, RAMP[1:]):
            if t <= t1:
                f = (t - t0) / (t1 - t0) if t1 > t0 else 0
                return tuple(int(round(c0[i] + (c1[i] - c0[i]) * f)) for i in range(3)) + (255,)
        return RAMP[-1][1] + (255,)

    def ramp_image(w, h):
        img = Image.new("RGBA", (w, h))
        d = ImageDraw.Draw(img)
        for y in range(h):
            d.line([(0, y), (w, y)], fill=gold(y / max(1, h - 1)))
        return img

    def icon(px):
        """Miso Noir: a black tile in a hairline gold bezel, three faint rows and a gold scroll bar."""
        big = px * 8 if px < 200 else px * 3
        radius = int(big * 0.225)
        img = Image.new("RGBA", (big, big), (0, 0, 0, 0))
        bezel = max(2, int(big * 0.028))
        outer = Image.new("L", (big, big), 0)
        ImageDraw.Draw(outer).rounded_rectangle([0, 0, big - 1, big - 1], radius=radius, fill=255)
        img.paste(ramp_image(big, big), (0, 0), outer)
        inner = Image.new("L", (big, big), 0)
        ImageDraw.Draw(inner).rounded_rectangle([bezel, bezel, big - 1 - bezel, big - 1 - bezel],
                                                radius=radius - bezel, fill=255)
        img.paste(Image.new("RGBA", (big, big), (0, 0, 0, 255)), (0, 0), inner)
        d = ImageDraw.Draw(img)
        # three list rows in dark bronze
        row_w = max(2, int(big * 0.05))
        for i, y in enumerate((0.33, 0.50, 0.67)):
            x0, x1 = big * 0.22, big * (0.62 if i != 1 else 0.52)
            d.rounded_rectangle([x0, big * y - row_w / 2, x1, big * y + row_w / 2], radius=row_w / 2,
                                fill=(0x5A, 0x44, 0x22, 255))
        # the scroll bar: the gold ramp, a capsule near the right edge
        bw, top, bottom = max(3, int(big * 0.075)), int(big * 0.20), int(big * 0.62)
        bx = int(big * 0.74)
        bar = ramp_image(bw, bottom - top)
        cap = Image.new("L", bar.size, 0)
        ImageDraw.Draw(cap).rounded_rectangle([0, 0, bw - 1, bottom - top - 1], radius=bw // 2, fill=255)
        img.paste(bar, (bx, top), cap)
        return img.resize((px, px), Image.LANCZOS)

    for name, px in (("NoirScroll.png", 29), ("NoirScroll@2x.png", 58), ("NoirScroll@3x.png", 87)):
        icon(px).save(os.path.join(OUT, name))
        print(f"  {name:18s} {px}x{px}")
    os.makedirs("art", exist_ok=True)
    icon(512).save(os.path.join("art", "noirscroll-icon.png"))
    print("  art/noirscroll-icon.png 512x512")
