# SPDX-License-Identifier: GPL-3.0-only
"""Sample pictures of Aura Glass settings on a 430 x 932 pt (iPhone 14 Pro Max) Home Screen.

Simulated: the refraction comes from the CPU port of the real shader (shader_ref.py) with the
real per-surface numbers from LGHostRegistry.h; the layers SpringBoard adds on top (tint, rim,
bevel, shadow) follow LGGlassView.m / GlassMaterial.h; the stock iOS materials underneath are
approximated with a blur and a tint. Pictures of the phone itself are the proof, these are for
choosing.

    python make_samples.py <icon dir> <out dir>

<icon dir> holds <bundle id>-large.png icons (any SnowBoard IconBundles folder).
"""
import math
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import shader_ref as sr  # noqa: E402

S = 3                     # device pixels per point
PW, PH = 430, 932         # points
W, H = PW * S, PH * S
F = np.float32
FONT_DIR = "C:/Windows/Fonts"

GOLD = [(0xFF, 0xF8, 0xE6), (0xEF, 0xD4, 0x9A), (0xCD, 0xA5, 0x60), (0xA2, 0x7A, 0x3A)]


def font(size_pt, weight="regular"):
    name = {"regular": "segoeui.ttf", "semibold": "seguisb.ttf", "bold": "segoeuib.ttf"}[weight]
    return ImageFont.truetype(os.path.join(FONT_DIR, name), int(round(size_pt * S)))


def to_img(a):
    return Image.fromarray((np.clip(a, 0.0, 1.0) * 255.0 + 0.5).astype(np.uint8))


def to_arr(img):
    return np.asarray(img.convert("RGB"), dtype=F) / 255.0


def blur(a, sigma_pt):
    return to_arr(to_img(a).filter(ImageFilter.GaussianBlur(sigma_pt * S)))


def over(dst, colour, alpha):
    """Source-over of a flat colour (3,) or an image (H, W, 3) with alpha (H, W) or scalar."""
    a = alpha[..., None] if isinstance(alpha, np.ndarray) else alpha
    return dst * (1.0 - a) + np.asarray(colour, dtype=F) * a


# ---------------------------------------------------------------- wallpapers

def wallpaper(kind):
    ys, xs = np.mgrid[0:H, 0:W].astype(F)
    u, v = xs / W, ys / H
    img = np.zeros((H, W, 3), dtype=F)
    if kind == "dusk":
        top, mid, bot = np.array([0.07, 0.05, 0.22]), np.array([0.55, 0.16, 0.46]), np.array([0.98, 0.52, 0.24])
        t = v[..., None]
        img = np.where(t < 0.55, top + (mid - top) * (t / 0.55), mid + (bot - mid) * ((t - 0.55) / 0.45)).astype(F)
        blobs = [(0.20, 0.30, 0.22, (0.10, 0.55, 0.95)), (0.85, 0.18, 0.20, (0.95, 0.30, 0.55)),
                 (0.70, 0.62, 0.26, (1.00, 0.80, 0.30)), (0.15, 0.80, 0.24, (0.35, 0.15, 0.75)),
                 (0.55, 0.93, 0.18, (0.20, 0.85, 0.80))]
        for bx, by, br, col in blobs:
            g = np.exp(-(((u - bx) ** 2 + ((v - by) * H / W) ** 2) / (2 * br * br)))
            img = img + g[..., None] * (np.array(col, dtype=F) - img) * 0.75
        # ridges give the lens something to bend
        for k, (ang, freq, amp) in enumerate([(0.55, 34.0, 0.065), (-0.9, 21.0, 0.045)]):
            wave = np.sin((u * math.cos(ang) + v * H / W * math.sin(ang)) * freq * math.pi + k)
            img = img + (np.clip(wave, 0.92, 1.0) - 0.92)[..., None] / 0.08 * amp
    else:  # noir
        img[:] = np.array([0.012, 0.012, 0.014])
        gold = np.array([0xCD, 0xA5, 0x60], dtype=F) / 255.0
        for bx, by, br, k in [(0.82, 0.12, 0.30, 0.22), (0.10, 0.55, 0.26, 0.10), (0.60, 0.95, 0.34, 0.26)]:
            g = np.exp(-(((u - bx) ** 2 + ((v - by) * H / W) ** 2) / (2 * br * br)))
            img = img + g[..., None] * gold * k
        for cx, cy, rad, wid, amp in [(1.05, 1.02, 0.62, 0.0030, 0.85), (1.05, 1.02, 0.52, 0.0018, 0.55),
                                      (-0.10, 0.30, 0.55, 0.0022, 0.40), (1.05, 1.02, 0.74, 0.0014, 0.35)]:
            d = np.sqrt((u - cx) ** 2 + ((v - cy) * H / W) ** 2)
            line = np.exp(-((d - rad) ** 2) / (2 * wid * wid))
            img = img + line[..., None] * gold * amp
    return np.clip(img, 0.0, 1.0).astype(F)


# ---------------------------------------------------------------- geometry helpers

def shape_mask(w, h, radius_px):
    sd = sr.shape_fields(w, h, radius_px)[0]
    return np.clip(0.5 - sd, 0.0, 1.0), sd


def diagonal_gradient(w, h, start, end, stops):
    """stops: [(location, (r, g, b), alpha)] -> rgb (h, w, 3), alpha (h, w)."""
    ys, xs = np.mgrid[0:h, 0:w].astype(F)
    px, py = (xs + 0.5) / w, (ys + 0.5) / h
    dx, dy = end[0] - start[0], end[1] - start[1]
    t = np.clip(((px - start[0]) * dx + (py - start[1]) * dy) / (dx * dx + dy * dy), 0.0, 1.0)
    rgb = np.zeros((h, w, 3), dtype=F)
    alpha = np.zeros((h, w), dtype=F)
    for (l0, c0, a0), (l1, c1, a1) in zip(stops[:-1], stops[1:]):
        m = (t >= l0) & (t <= l1)
        k = np.where(m, (t - l0) / max(l1 - l0, 1e-6), 0.0)
        rgb = np.where(m[..., None], np.array(c0, dtype=F) / 255.0 + (np.array(c1, dtype=F) - np.array(c0, dtype=F)) / 255.0 * k[..., None], rgb)
        alpha = np.where(m, a0 + (a1 - a0) * k, alpha)
    return rgb, alpha


def stroke(sd, width_px):
    """Coverage of a border of `width_px` drawn inside the outline."""
    return np.clip(0.5 - sd, 0.0, 1.0) * np.clip(0.5 + sd + width_px, 0.0, 1.0)


# ---------------------------------------------------------------- the glass itself

HOSTS = {
    #            bezelRatio      thick refr  index blur  spec  light tint    dark tint
    "dock":   (0.16,            20.0, 2.7,  1.60, 1.4,  0.80, "#FFFFFF0D", "#00000000"),
    "folder": (36.0 / 288.0,    28.0, 2.35, 1.80, 0.0,  1.0,  "#FFFFFF08", "#00000000"),
    "banner": (0.25,            22.0, 1.6,  1.60, 3.0,  1.0,  "#FFFFFF99", "#00000080"),
    "pill":   ((28.0 / 220.0) * 1.08, 18.0, 1.6, 1.70, 1.0, 1.0, "#FFFFFF1A", "#00000000"),
}


def live_refraction(region, w_pt, h_pt, radius_pt, host, dark, res_boost=1.0):
    """What the backboardd shader draws for one surface. Returns rgb, alpha at device size."""
    bezel_ratio, thick, refr, index, blur_px, spec, light, dark_hex = HOSTS[host]
    h, w = region.shape[:2]
    scale = min(0.75, max(0.25, math.sqrt(8000.0 / (w_pt * h_pt)))) * res_boost
    scale = min(scale, 1.0)
    tw, th = max(8, int(round(w * scale))), max(8, int(round(h * scale)))
    tex = to_arr(to_img(region).resize((tw, th), Image.BILINEAR))
    src = np.concatenate([tex, np.ones((th, tw, 1), dtype=F)], axis=-1)
    shortest = float(min(tw, th))
    bucket = round(min(0.5, radius_pt / min(w_pt, h_pt)) * 32.0)
    k = res_boost if res_boost > 1.0 else 1.0
    u = sr.Uniforms(
        radius=(bucket / 32.0) * shortest,
        bezel=min(bezel_ratio * shortest, 34.0 * k),
        glass_thickness=thick * k, refraction_scale=refr, refractive_index=index,
        glare_strength=0.5 * (spec if host == "dock" else 1.0),
        tint=sr.hex_rgba(dark_hex if dark else light),
        diffusion_radius=min(max(blur_px * k, 0.0), shortest * 0.045),
        dock_optics=(host == "dock"),
    )
    out = sr.shade(src, u)
    rgb = to_arr(to_img(out[..., :3]).resize((w, h), Image.BILINEAR))
    alpha = np.asarray(Image.fromarray((out[..., 3] * 255).astype(np.uint8)).resize((w, h), Image.BILINEAR), dtype=F) / 255.0
    return rgb, alpha


def native_material(canvas, x, y, w, h, dark, strength=1.0):
    """Stand-in for the stock iOS platter behind a surface: wide blur, more colour, a grey veil."""
    pad = 40 * S
    x0, y0, x1, y1 = max(0, x - pad), max(0, y - pad), min(W, x + w + pad), min(H, y + h + pad)
    soft = blur(canvas[y0:y1, x0:x1], 22.0)[y - y0:y - y0 + h, x - x0:x - x0 + w]
    luma = (soft @ sr.LUMA)[..., None]
    soft = np.clip(luma + (soft - luma) * 1.6, 0.0, 1.0)
    veil = np.array([0.11, 0.11, 0.12] if dark else [0.96, 0.96, 0.97], dtype=F)
    return over(soft, veil, (0.52 if dark else 0.55) * strength)


def accent_stops(accent, alphas, locations):
    """Rim gradient stops in white or in the Miso Noir gold ramp."""
    if accent == "white":
        cols = [(255, 255, 255)] * len(alphas)
    else:
        ramp = GOLD if len(alphas) == 4 else [GOLD[0], GOLD[1], GOLD[3]]
        cols = ramp[:len(alphas)]
    return [(l, c, a) for l, c, a in zip(locations, cols, alphas)]


def glass_view(canvas, rect_pt, radius_pt, host, level, tint, accent, dark=True, darken=True,
               wallpaper_img=None, res_boost=1.0, shadow=True):
    """LGGlassView as used for the Dock and folder icons: one clear lens over the wallpaper."""
    xp, yp, wp, hp = rect_pt
    x, y, w, h = int(xp * S), int(yp * S), int(wp * S), int(hp * S)
    rad = radius_pt * S
    mask, sd = shape_mask(w, h, rad)
    if shadow and level > 0:
        sh = np.zeros((H, W), dtype=F)
        sh[y:y + h, x:x + w] = mask
        shi = Image.fromarray((sh * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(8 * S * 0.5))
        sha = np.roll(np.asarray(shi, dtype=F) / 255.0, 3 * S, axis=0) * 0.20 * level
        sha[y:y + h, x:x + w] *= (1.0 - mask)
        canvas[:] = over(canvas, (0, 0, 0), sha)
    behind = canvas[y:y + h, x:x + w].copy()
    under = over(behind, native_material(canvas, x, y, w, h, dark), (1.0 - level) * mask)

    rgb, a = live_refraction(behind, wp, hp, radius_pt, host, dark, res_boost)
    g = over(under, rgb, a)
    # wallpaperCore: softened wallpaper at 40 %, feathered in from the rim (Dock only)
    if host == "dock" and wallpaper_img is not None:
        core = blur(wallpaper_img[max(0, y - 30):y + h + 30, max(0, x - 30):x + w + 30], 3.0)
        core = core[y - max(0, y - 30):, x - max(0, x - 30):][:h, :w]
        inset = np.clip((-sd - 1.5 * S) / (4.0 * S), 0.0, 1.0)
        g = over(g, core, 0.40 * inset * inset * (3.0 - 2.0 * inset))
    # adaptiveTint (LGGlassView -updateBackdropLuma:tintStrength:)
    luma = float((behind @ sr.LUMA).mean())
    delta = min(max(luma, 0.0), 1.0) - 0.5
    lighten = delta < 0.0
    dist = (-delta / 0.5) if lighten else (delta / 0.5)
    op = dist * dist * (3.0 - 2.0 * dist) * (0.18 if lighten else 0.15) * tint
    density = 0.45 * tint * tint
    comb = density + op * (1.0 - density)
    white = (0.96 * density + (1.0 if lighten else 0.0) * op * (1.0 - density)) / comb if comb > 0 else 0.96
    veil = np.array([white] * 3, dtype=F)
    if accent == "noir":
        veil = np.array([0.045, 0.036, 0.022], dtype=F)       # smoked, slightly warm
        comb = min(0.80, 0.22 + 0.95 * tint)
    g = over(g, veil, comb)
    if dark and darken and accent != "noir":
        g = over(g, (0, 0, 0), 0.24)
    # topGlow: 8 pt, 14 % -> 0
    ys = (np.arange(h, dtype=F) + 0.5) / (8.0 * S)
    glow = np.clip(1.0 - ys, 0.0, 1.0)[:, None] * np.ones((1, w), dtype=F) * 0.14
    glow_col = (255, 255, 255) if accent == "white" else GOLD[0]
    g = over(g, np.array(glow_col, dtype=F) / 255.0, glow)
    # rim: 0.8 pt gradient stroke
    boost = 1.0 if accent == "white" else 1.55
    stops = accent_stops(accent, [min(1.0, 0.52 * boost), 0.16 * boost, 0.04 * boost * 2.0 if accent != "white" else 0.04], [0.0, 0.34, 1.0])
    rrgb, ra = diagonal_gradient(w, h, (0.03, 0.0), (0.97, 1.0), stops)
    g = over(g, rrgb, ra * stroke(sd, 0.8 * S))
    canvas[y:y + h, x:x + w] = over(under, g, level * mask)


def chrome_material(canvas, rect_pt, radius_pt, host, level, tint, accent, dark=True, darken=True, res_boost=1.0):
    """LGApplyMaterial + live backdrop, as used for notifications and the Search pill:
    the stock platter stays, the lens is laid over it at 64 %, then tint, bevel and highlight."""
    xp, yp, wp, hp = rect_pt
    x, y, w, h = int(xp * S), int(yp * S), int(wp * S), int(hp * S)
    rad = radius_pt * S
    mask, sd = shape_mask(w, h, rad)
    behind = canvas[y:y + h, x:x + w].copy()
    g = native_material(canvas, x, y, w, h, dark)
    if level > 0:
        rgb, a = live_refraction(behind, wp, hp, radius_pt, host, dark, res_boost)
        g = over(g, rgb, a * 0.64 * level)
        blend = tint * tint * (3.0 - 2.0 * tint)
        opacity = level * (0.025 + 0.42 * blend)
        shade = 0.24 * level if (dark and darken) else 0.0
        alpha = shade + opacity * (1.0 - shade)
        white = opacity * (1.0 - shade) / alpha if alpha > 0 else 1.0
        veil = np.array([white] * 3, dtype=F)
        if accent == "noir":
            veil, alpha = np.array([0.045, 0.036, 0.022], dtype=F), min(0.78, 0.25 + 0.85 * tint) * level
        g = over(g, veil, alpha)
        # bevel: five-stop diagonal, soft falloff inwards
        short = min(w, h)
        width = min(8.0 * S, min(short * 0.11, rad * 0.34))
        bev = np.zeros((h, w), dtype=F)
        bw = width
        for op in (0.10, 0.18, 0.27, 0.42):
            bev = bev + (1.0 - bev) * stroke(sd, bw) * op
            bw *= 0.55
        brgb, ba = diagonal_gradient(w, h, (0.03, 0.0), (0.97, 1.0), [
            (0.0, (255, 255, 255), 0.36), (0.30, (255, 255, 255), 0.05), (0.54, (0, 0, 0), 0.26),
            (0.77, (0, 0, 0), 0.57), (1.0, (0, 0, 0), 0.08)])
        if accent != "white":
            brgb = np.where((brgb.sum(-1, keepdims=True) > 1.5), np.array(GOLD[1], dtype=F) / 255.0, brgb)
        g = over(g, brgb, ba * bev * level)
        boost = 1.0 if accent == "white" else 1.0
        stops = accent_stops(accent, [0.88 * boost, 0.29 * boost if accent == "white" else 0.50, 0.09 if accent == "white" else 0.30, 0.70 * boost], [0.0, 0.22, 0.56, 1.0])
        hrgb, ha = diagonal_gradient(w, h, (0.02, 0.10), (0.96, 0.94), stops)
        g = over(g, hrgb, ha * stroke(sd, min(0.84 * S, short * 0.10)) * level)
        g = over(g, (0, 0, 0), stroke(sd, 0.65 * S) * 0.34 * level * 0.5)
    canvas[y:y + h, x:x + w] = over(behind, g, mask)


# ---------------------------------------------------------------- the Home Screen

DOCK_ICONS = ["com.apple.mobilephone", "com.apple.mobilesafari", "com.apple.MobileSMS", "com.apple.Music"]
GRID = [
    ("com.apple.mobilemail", "Mail"), ("com.apple.camera", "Camera"), ("com.apple.Maps", "Maps"), ("com.apple.mobileslideshow", "Photos"),
    ("com.apple.weather", "Weather"), ("com.apple.mobilenotes", "Notes"), ("FOLDER", "Finance"), ("com.apple.AppStore", "App Store"),
    ("com.apple.Health", "Health"), ("com.apple.mobiletimer", "Clock"), ("com.apple.reminders", "Reminders"), ("com.apple.Preferences", "Settings"),
]
FOLDER_MINIS = ["com.apple.stocks", "com.apple.calculator", "com.apple.Passbook", "com.apple.mobilecal", "com.apple.podcasts", "com.apple.tv"]
ICON = 64
DOCK = (12.0, 824.0, 406.0, 96.0, 37.0)        # x, y, w, h, radius (pt)
PILL = (176.0, 780.0, 78.0, 30.0, 15.0)
BANNER = (8.0, 62.0, 414.0, 76.0, 24.0)


def load_icon(icon_dir, bundle, size_pt):
    path = os.path.join(icon_dir, bundle + "-large.png")
    if not os.path.exists(path):
        return None
    return Image.open(path).convert("RGBA").resize((int(size_pt * S), int(size_pt * S)), Image.LANCZOS)


def paste(canvas, icon, x_pt, y_pt):
    if icon is None:
        return
    a = np.asarray(icon, dtype=F) / 255.0
    x, y = int(x_pt * S), int(y_pt * S)
    h, w = a.shape[:2]
    canvas[y:y + h, x:x + w] = over(canvas[y:y + h, x:x + w], a[..., :3], a[..., 3])


def text(canvas, s, x_pt, y_pt, size, weight="regular", fill=(255, 255, 255), anchor="la", alpha=1.0, shadow=False):
    img = to_img(canvas)
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    f = font(size, weight)
    if shadow:
        d.text((x_pt * S, y_pt * S + S), s, font=f, fill=(0, 0, 0, 110), anchor=anchor)
        layer = layer.filter(ImageFilter.GaussianBlur(1.2 * S))
        d = ImageDraw.Draw(layer)
    d.text((x_pt * S, y_pt * S), s, font=f, fill=fill + (int(255 * alpha),), anchor=anchor)
    canvas[:] = to_arr(Image.alpha_composite(img.convert("RGBA"), layer))


def home_screen(icon_dir, wall_kind, level, tint, accent, banner=True, res_boost=1.0):
    wall = wallpaper(wall_kind)
    c = wall.copy()
    col_x = [32.0 + k * (ICON + (PW - 64.0 - 4 * ICON) / 3.0) for k in range(4)]
    row_y = [248.0 + r * 106.0 for r in range(3)]
    # glass that sits under the icons: Dock, folder icon, Search pill
    dx, dy, dw, dh, dr = DOCK
    glass_view(c, (dx, dy, dw, dh), dr, "dock", level, tint, accent, wallpaper_img=wall, res_boost=res_boost)
    for i, (bundle, label) in enumerate(GRID):
        x, y = col_x[i % 4], row_y[i // 4]
        if bundle == "FOLDER":
            glass_view(c, (x, y, ICON, ICON), 14.4, "folder", level, tint, accent, res_boost=res_boost, shadow=False)
            for j, mini in enumerate(FOLDER_MINIS):
                paste(c, load_icon(icon_dir, mini, 14.5), x + 6.5 + (j % 3) * 18.2, y + 6.5 + (j // 3) * 18.2)
        else:
            paste(c, load_icon(icon_dir, bundle, ICON), x, y)
        text(c, label, x + ICON / 2, y + ICON + 5.5, 11.5, "regular", anchor="ma", shadow=True)
    px_, py_, pw_, ph_, pr_ = PILL
    chrome_material(c, (px_, py_, pw_, ph_), pr_, "pill", level, tint, accent, res_boost=res_boost)
    text(c, "Search", px_ + pw_ / 2 + 7, py_ + ph_ / 2 - 0.5, 12.5, "regular", anchor="mm", alpha=0.92)
    d = ImageDraw.Draw(im := to_img(c))
    cx, cy = (px_ + 17) * S, (py_ + ph_ / 2 - 0.5) * S
    d.ellipse([cx - 4.2 * S, cy - 4.2 * S, cx + 2.6 * S, cy + 2.6 * S], outline=(255, 255, 255), width=int(1.3 * S))
    d.line([cx + 2.0 * S, cy + 2.0 * S, cx + 5.0 * S, cy + 5.0 * S], fill=(255, 255, 255), width=int(1.4 * S))
    c[:] = to_arr(im)
    gap = (dw - 4 * ICON) / 5.0
    for k, bundle in enumerate(DOCK_ICONS):
        paste(c, load_icon(icon_dir, bundle, ICON), dx + gap + k * (ICON + gap), dy + (dh - ICON) / 2)
    # status bar and Dynamic Island
    text(c, "9:41", 52, 17, 16.5, "semibold")
    d = ImageDraw.Draw(im := to_img(c))
    d.rounded_rectangle([152 * S, 11 * S, 278 * S, 48 * S], radius=18.5 * S, fill=(0, 0, 0))
    d.rounded_rectangle([356 * S, 20 * S, 381 * S, 32 * S], radius=3.6 * S, outline=(255, 255, 255), width=S)
    d.rounded_rectangle([358 * S, 22 * S, 374 * S, 30 * S], radius=2 * S, fill=(255, 255, 255))
    c[:] = to_arr(im)
    if banner:
        bx, by, bw, bh, br = BANNER
        chrome_material(c, (bx, by, bw, bh), br, "banner", level, tint, accent, res_boost=res_boost)
        paste(c, load_icon(icon_dir, "com.apple.MobileSMS", 38), bx + 13, by + 19)
        text(c, "Messages", bx + 62, by + 16, 15, "semibold")
        text(c, "now", bx + bw - 16, by + 17, 12.5, "regular", anchor="ra", alpha=0.6)
        text(c, "This is how a notification looks on the glass.", bx + 62, by + 38, 14, "regular", alpha=0.92)
    return c


def crop(c, rect_pt):
    x, y, w, h = [int(v * S) for v in rect_pt]
    return c[y:y + h, x:x + w]


def sheet(title, subtitle, columns, rows, out_path, footer):
    """columns: [(label, sublabel)], rows: [[canvas per column]]. One phone per cell plus a Dock close-up."""
    pad, gap, head = 40, 26, 150
    cell_w, cell_h = PW, PH
    zoom_h = 300
    total_w = pad * 2 + len(columns) * cell_w + (len(columns) - 1) * gap
    total_h = head + len(rows) * (cell_h + zoom_h + 54) + 70
    img = Image.new("RGB", (total_w, total_h), (14, 14, 16))
    d = ImageDraw.Draw(img)
    f_title = ImageFont.truetype(os.path.join(FONT_DIR, "seguisb.ttf"), 34)
    f_sub = ImageFont.truetype(os.path.join(FONT_DIR, "segoeui.ttf"), 19)
    f_lab = ImageFont.truetype(os.path.join(FONT_DIR, "seguisb.ttf"), 25)
    f_small = ImageFont.truetype(os.path.join(FONT_DIR, "segoeui.ttf"), 17)
    d.text((pad, 26), title, font=f_title, fill=(245, 245, 247))
    d.text((pad, 74), subtitle, font=f_sub, fill=(160, 160, 168))
    for k, (label, sub) in enumerate(columns):
        x = pad + k * (cell_w + gap)
        d.text((x, 108), label, font=f_lab, fill=(239, 212, 154))
        d.text((x + d.textlength(label, font=f_lab) + 12, 114), sub, font=f_small, fill=(160, 160, 168))
    y = head
    for row in rows:
        for k, c in enumerate(row):
            x = pad + k * (cell_w + gap)
            phone = to_img(c).resize((cell_w, cell_h), Image.LANCZOS)
            m = Image.new("L", (cell_w, cell_h), 0)
            ImageDraw.Draw(m).rounded_rectangle([0, 0, cell_w - 1, cell_h - 1], radius=54, fill=255)
            img.paste(phone, (x, y), m)
            ImageDraw.Draw(img).rounded_rectangle([x, y, x + cell_w - 1, y + cell_h - 1], radius=54, outline=(60, 60, 66), width=2)
            z = to_img(crop(c, (4, 814, 86, 60))).resize((cell_w, zoom_h), Image.LANCZOS)
            img.paste(z, (x, y + cell_h + 12))
            ImageDraw.Draw(img).rectangle([x, y + cell_h + 12, x + cell_w - 1, y + cell_h + 12 + zoom_h - 1], outline=(60, 60, 66), width=1)
            ImageDraw.Draw(img).text((x + 8, y + cell_h + 16), "Dock corner, enlarged", font=f_small, fill=(200, 200, 205))
        y += cell_h + zoom_h + 54
    ImageDraw.Draw(img).text((pad, total_h - 48), footer, font=f_small, fill=(130, 130, 138))
    img.save(out_path, optimize=True)
    return out_path


FOOTER = ("Simulated on this PC from the tweak's own shader maths and layer recipe (430 x 932 pt, dark mode). "
          "Colours of the stock iOS blur are approximate.")


def main():
    icon_dir, out_dir = sys.argv[1], sys.argv[2]
    os.makedirs(out_dir, exist_ok=True)
    which = sys.argv[3:] or ["strength", "accent"]
    if "strength" in which:
        cols = [("A  Clear", "glass 100, tint 0"), ("B  Balanced", "glass 100, tint 35 (today's default)"),
                ("C  Soft", "glass 65, tint 35"), ("D  Dense", "glass 35, tint 80")]
        vals = [(1.0, 0.0), (1.0, 0.35), (0.65, 0.35), (0.35, 0.80)]
        rows = [[home_screen(icon_dir, wk, lv, tn, "white") for lv, tn in vals] for wk in ("noir", "dusk")]
        print(sheet("1. How strong should the glass be?", "Same white rim in all four. Top row: dark wallpaper. Bottom row: colourful wallpaper.",
                    cols, rows, os.path.join(out_dir, "sample-1-strength.png"), FOOTER))
    if "accent" in which:
        cols = [("A  White rim", "as it ships"), ("B  Gold rim", "Miso Noir gold on the edges"),
                ("C  Noir Gold", "gold rim + smoked glass")]
        rows = [[home_screen(icon_dir, wk, 1.0, 0.35, ac) for ac in ("white", "gold", "noir")] for wk in ("noir", "dusk")]
        print(sheet("2. Which edge colour?", "All three at Balanced strength. Top row: dark wallpaper. Bottom row: colourful wallpaper.",
                    cols, rows, os.path.join(out_dir, "sample-2-accent.png"), FOOTER))


if __name__ == "__main__":
    main()
