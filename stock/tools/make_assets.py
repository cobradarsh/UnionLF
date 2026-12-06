"""Draws the two pictures the stock app ships with: its icon, and a made-up chat the self-test reads.

    python stock/tools/make_assets.py <repo>

Needs Pillow and Windows' Segoe UI font (falls back to Arial, then Pillow's own font)."""
import sys, os
from PIL import Image, ImageDraw, ImageFont


def bez(p0, p1, p2, p3, n=80):
    out = []
    for i in range(n + 1):
        t = i / n
        u = 1 - t
        out.append((u * u * u * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t * t * t * p3[0],
                    u * u * u * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t * t * t * p3[1]))
    return out


def wing():
    """The Wingman Plus bubble's wing (WPLook.m), in a 0..100 box."""
    P0, T = (23, 50), (81, 35)
    N1, N2, N3 = (57, 45), (49, 57), (38, 67)
    return (bez(P0, (24, 28), (60, 24), T) + bez(T, (85, 44), (70, 47), N1) + bez(N1, (82, 50), (73, 65), N2)
            + bez(N2, (70, 62), (60, 76), N3) + bez(N3, (28, 68), (22, 60), P0))


def gradient(size, c0, c1):
    """top-left to bottom-right"""
    small = Image.new("RGB", (64, 64))
    px = small.load()
    for y in range(64):
        for x in range(64):
            t = (x + y) / 126
            px[x, y] = tuple(int(round(c0[i] + (c1[i] - c0[i]) * t)) for i in range(3))
    return small.resize((size, size), Image.BILINEAR)


def icon(path):
    S = 2048
    img = gradient(S, (0x2B, 0x20, 0x5C), (0x10, 0x0E, 0x1A))
    # a soft purple disc behind the wing
    glow = Image.new("L", (S, S), 0)
    ImageDraw.Draw(glow).ellipse((S * 0.14, S * 0.14, S * 0.86, S * 0.86), fill=70)
    img.paste(Image.new("RGB", (S, S), (0x7C, 0x5C, 0xFF)), (0, 0), glow)
    k, cx, cy = 1.36, 51.5, 48.0                    # wing scaled about its own middle, centred on the icon
    pts = [((50 + (x - cx) * k) / 100 * S, (50 + (y - cy) * k) / 100 * S) for x, y in wing()]
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).polygon(pts, fill=255)
    img.paste(gradient(S, (0xEE, 0xE8, 0xFF), (0x9C, 0x84, 0xFF)), (0, 0), mask)
    line = Image.new("L", (S, S), 0)
    ImageDraw.Draw(line).line(pts + pts[:2], fill=255, width=int(S * 0.016), joint="curve")
    img.paste(Image.new("RGB", (S, S), (255, 255, 255)), (0, 0), line)
    img.resize((1024, 1024), Image.LANCZOS).save(path)          # RGB: an app icon may not have transparency


def font(px, bold=False):
    for name in (("segoeuib.ttf" if bold else "segoeui.ttf"), ("arialbd.ttf" if bold else "arial.ttf")):
        try:
            return ImageFont.truetype(os.path.join("C:/Windows/Fonts", name), px)
        except OSError:
            pass
    return ImageFont.load_default()


def wrap(d, text, f, width):
    lines, cur = [], ""
    for w in text.split():
        t = (cur + " " + w).strip()
        if d.textlength(t, font=f) <= width:
            cur = t
        else:
            lines.append(cur)
            cur = w
    if cur:
        lines.append(cur)
    return lines


def chat(path):
    W, H = 1170, 2532
    img = Image.new("RGB", (W, H), (0xEC, 0xE5, 0xDD))
    d = ImageDraw.Draw(img)
    d.rectangle((0, 0, W, 290), fill=(0xF6, 0xF6, 0xF6))
    d.text((60, 70), "9:41", font=font(48, True), fill=(0, 0, 0))
    d.ellipse((150, 160, 250, 260), fill=(0xB0, 0xB8, 0xC0))
    d.text((280, 160), "Priya", font=font(52, True), fill=(0, 0, 0))
    d.text((280, 222), "online", font=font(36), fill=(0x60, 0x60, 0x60))
    d.rounded_rectangle((W / 2 - 110, 330, W / 2 + 110, 400), 20, fill=(0xD9, 0xE6, 0xF0))
    d.text((W / 2 - 62, 340), "Today", font=font(38), fill=(0x40, 0x50, 0x60))
    msgs = [
        ("them", "Hey! How was the trek this weekend?", "10:02"),
        ("me", "Brutal climb, unreal view. My legs filed a complaint.", "10:05"),
        ("them", "Haha I can imagine. I have been wanting to do Kudremukh for ages", "10:06"),
        ("them", "Do you go often or was this a one time madness?", "10:06"),
        ("me", "Twice a month if work behaves. You should come along next time.", "10:09"),
        ("them", "Only if there is filter coffee at the top", "10:10"),
    ]
    f, ft = font(46), font(30)
    y = 450
    for who, text, when in msgs:
        lines = wrap(d, text, f, 720)
        tw = max(d.textlength(l, font=f) for l in lines)
        bw, bh = tw + 80, len(lines) * 62 + 78
        x = 40 if who == "them" else W - 40 - bw
        d.rounded_rectangle((x, y, x + bw, y + bh), 34, fill=(255, 255, 255) if who == "them" else (0xD9, 0xFD, 0xD3))
        for i, l in enumerate(lines):
            d.text((x + 40, y + 24 + i * 62), l, font=f, fill=(0x11, 0x11, 0x11))
        d.text((x + bw - 40 - d.textlength(when, font=ft), y + bh - 46), when, font=ft, fill=(0x70, 0x78, 0x80))
        y += bh + 28
    d.rectangle((0, H - 220, W, H), fill=(0xF6, 0xF6, 0xF6))
    d.rounded_rectangle((150, H - 190, W - 220, H - 90), 50, fill=(255, 255, 255), outline=(0xD0, 0xD0, 0xD0), width=2)
    img.save(path, optimize=True)


if __name__ == "__main__":
    repo = sys.argv[1]
    icon_dir = os.path.join(repo, "stock", "App", "Assets.xcassets", "AppIcon.appiconset")
    os.makedirs(icon_dir, exist_ok=True)
    icon(os.path.join(icon_dir, "icon-1024.png"))
    chat(os.path.join(repo, "stock", "App", "sample-chat.png"))
    print("icon and sample chat written")
