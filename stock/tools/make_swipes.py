"""Writes made-up swipes for stock/tools/lex_test.c: the path a finger could draw for common words on the Wingman
keyboard of a 440-point-wide iPhone (keys 38 wide and 6 apart, rows 56 apart).

    python stock/tools/make_swipes.py stock/Keyboard/wa_words_en.txt swipes.txt [count] [seed]

A swipe aims near each letter (off by about a quarter of a key, more at the two ends), cuts the corners a little,
moves at an uneven speed and shakes slightly; words are picked as often as people type them.
"""
import math
import random
import sys

ROWS = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
PX, PY, KW = 44.0, 56.0, 38.0


def layout(width=440.0):
    key = {}
    for r, row in enumerate(ROWS):
        total = len(row) * KW + (len(row) - 1) * (PX - KW)
        x = (width - total) / 2 + KW / 2
        for ch in row:
            key[ch] = (x, r * PY + 22.5)
            x += PX
    return key


KEY = layout()


def keyseq(word):
    out = []
    for ch in word.lower():
        if ch in KEY and (not out or out[-1] != ch):
            out.append(ch)
    return "".join(out)


def swipe(ks, rng, noise):
    aim = []
    for i, ch in enumerate(ks):
        cx, cy = KEY[ch]
        edge = 1.3 if i in (0, len(ks) - 1) else 1.0
        aim.append((cx + rng.gauss(0, noise * PX * edge), cy + rng.gauss(0, noise * PY * 0.8)))
    pts = [aim[0]]
    for i in range(1, len(aim) - 1):
        (ax, ay), (bx, by), (cx, cy) = aim[i - 1], aim[i], aim[i + 1]
        mx, my = (ax + cx) / 2, (ay + cy) / 2
        dist = math.hypot(mx - bx, my - by) or 1.0
        move = min(dist * rng.uniform(0.0, 0.25), rng.uniform(0.0, 0.35) * PX)
        pts.append((bx + (mx - bx) / dist * move, by + (my - by) / dist * move))
    pts.append(aim[-1])
    dense, p = [], [pts[0]] + pts + [pts[-1]]
    for i in range(1, len(p) - 2):
        p0, p1, p2, p3 = p[i - 1], p[i], p[i + 1], p[i + 2]
        for s in range(20):
            t = s / 20
            dense.append(tuple(0.5 * (2 * p1[k] + (-p0[k] + p2[k]) * t + (2 * p0[k] - 5 * p1[k] + 4 * p2[k] - p3[k]) * t * t
                                      + (-p0[k] + 3 * p1[k] - 3 * p2[k] + p3[k]) * t ** 3) for k in range(2)))
    dense.append(pts[-1])
    out = []
    for i, (x, y) in enumerate(dense):
        if 0 < i < len(dense) - 1 and rng.random() < 0.35:
            continue
        out.append((x + rng.gauss(0, 1.2), y + rng.gauss(0, 1.2)))
    return out


def main():
    words_path, out_path = sys.argv[1], sys.argv[2]
    count = int(sys.argv[3]) if len(sys.argv) > 3 else 600
    rng = random.Random(int(sys.argv[4]) if len(sys.argv) > 4 else 99)
    pool = []
    for line in open(words_path, encoding="utf-8"):
        if line.startswith("#"):
            continue
        w, f = line.rstrip("\n").split("\t")
        if w.isalpha() and w == w.lower() and len(keyseq(w)) >= 2:
            pool.append((w, int(f)))
    picks = rng.choices(pool, weights=[2 ** (f / 14.0) for w, f in pool], k=count)
    with open(out_path, "w", encoding="utf-8", newline="\n") as o:
        for w, f in picks:
            pts = swipe(keyseq(w), rng, rng.choice([0.18, 0.22, 0.26, 0.30]))
            o.write(w + " " + " ".join(f"{x:.1f} {y:.1f}" for x, y in pts) + "\n")


if __name__ == "__main__":
    main()
