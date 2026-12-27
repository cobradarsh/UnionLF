#!/usr/bin/env python3
"""Draws the icons (Settings rows and the Smriti app): a gold sign on black, like the user's other tweaks. Needs Pillow; the results are in git."""
import math
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
N = 1024
LIGHT, DARK = (246, 220, 164), (196, 150, 78)


def gold():
    ramp = Image.new('RGB', (1, N))
    for y in range(N):
        t = y / (N - 1)
        ramp.putpixel((0, y), tuple(round(a + (b - a) * t) for a, b in zip(LIGHT, DARK)))
    return ramp.resize((N, N))


class Sign:
    def __init__(self):
        self.mask = Image.new('L', (N, N), 0)
        self.d = ImageDraw.Draw(self.mask)

    def line(self, points, width=62, fill=255):
        self.d.line(points, fill=fill, width=width, joint='curve')
        for x, y in (points[0], points[-1]):
            self.d.ellipse([x - width / 2, y - width / 2, x + width / 2, y + width / 2], fill=fill)

    def ring(self, x, y, r, width=62, start=0, end=360):
        self.line([(x + r * math.cos(math.radians(a)), y + r * math.sin(math.radians(a))) for a in range(start, end + 1, 3)], width)

    def disc(self, x, y, r, fill=255):
        self.d.ellipse([x - r, y - r, x + r, y + r], fill=fill)

    def box(self, x0, y0, x1, y1, r, width=62):
        self.d.rounded_rectangle([x0, y0, x1, y1], r, outline=255, width=width)


def prana(s):                     # a battery with a breath in it
    s.box(200, 330, 760, 694, 92)
    s.line([(836, 452), (836, 572)], 70)
    pts = [(300 + i * 4, 512 + 74 * math.sin(i / 90 * 2 * math.pi)) for i in range(91)]
    s.line(pts, 58)


def mudra(s):                     # a code: four dots, one of them pressed
    s.box(170, 340, 854, 684, 110)
    for i in range(4):
        s.disc(322 + i * 127, 512, 40 if i < 3 else 62)


def smriti(s):                    # a clock that runs back
    s.ring(512, 512, 290, 62, -60, 215)
    x, y = 512 + 290 * math.cos(math.radians(215)), 512 + 290 * math.sin(math.radians(215))
    s.d.polygon([(x - 130, y - 20), (x + 96, y - 96), (x + 70, y + 128)], fill=255)
    s.line([(512, 350), (512, 522), (626, 590)])


def vaidya(s):                    # a loop with a cross in it
    s.ring(512, 512, 306, 58, 20, 340)
    s.line([(512, 380), (512, 644)], 74)
    s.line([(380, 512), (644, 512)], 74)


def argala(s):                    # a bolt across a door
    s.box(230, 200, 794, 824, 80)
    s.line([(150, 512), (874, 512)], 92)
    s.disc(512, 512, 88, 255)
    s.disc(512, 512, 36, 0)


def dwarpal(s):                   # a guarded gate: an arch and a handset's wave
    s.line([(230, 812), (230, 480)] + [(512 + 282 * math.cos(math.radians(a)), 480 + 282 * math.sin(math.radians(a))) for a in range(180, 361, 4)] + [(794, 480), (794, 812)])
    s.line([(150, 812), (874, 812)], 58)
    s.disc(512, 560, 62)
    s.ring(512, 560, 150, 46, 205, 335)


def setu(s):                      # a bridge
    s.line([(140, 640), (884, 640)], 60)
    s.line([(330, 330), (330, 790)], 60)
    s.line([(694, 330), (694, 790)], 60)
    s.line([(330 + i * 364 / 40, 340 + 190 * math.sin(i / 40 * math.pi)) for i in range(41)], 44)
    s.line([(150, 560), (330, 340)], 44)
    s.line([(874, 560), (694, 340)], 44)


def icon(draw):
    s = Sign()
    draw(s)
    out = Image.new('RGB', (N, N), (7, 7, 8))
    glow = s.mask.filter(ImageFilter.GaussianBlur(36)).point(lambda v: v * 34 // 100)
    out.paste(Image.new('RGB', (N, N), DARK), (0, 0), glow)
    out.paste(gold(), (0, 0), s.mask)
    return out


def rounded(im, size):            # Settings does not cut the corners itself
    mask = Image.new('L', (N, N), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, N - 1, N - 1], 226, fill=255)
    edge = Image.new('L', (N, N), 0)
    ImageDraw.Draw(edge).rounded_rectangle([4, 4, N - 5, N - 5], 222, outline=90, width=14)
    im = im.copy()
    im.paste(Image.new('RGB', (N, N), DARK), (0, 0), ImageChops.multiply(edge, mask))
    im.putalpha(mask)
    return im.resize((size, size), Image.LANCZOS)


for name, draw in dict(prana=prana, mudra=mudra, vaidya=vaidya, argala=argala, dwarpal=dwarpal, setu=setu).items():
    big = icon(draw)
    for suffix, size in (('', 29), ('@2x', 58), ('@3x', 87)):
        rounded(big, size).save(ROOT / name / 'settings' / ('icon%s.png' % suffix), optimize=True)
big = icon(smriti)
(ROOT / 'mudra/app').mkdir(exist_ok=True)
for suffix, size in (('60x60@2x', 120), ('60x60@3x', 180)):
    big.resize((size, size), Image.LANCZOS).save(ROOT / ('mudra/app/AppIcon%s.png' % suffix), optimize=True)
if len(sys.argv) > 1:             # a sheet to look at
    sheet = Image.new('RGB', (7 * 200, 200), (28, 28, 30))
    for i, draw in enumerate((prana, mudra, smriti, vaidya, argala, dwarpal, setu)):
        im = rounded(icon(draw), 160)
        sheet.paste(im, (20 + i * 200, 20), im)
    sheet.save(sys.argv[1])
