# SPDX-License-Identifier: GPL-3.0-only
"""CPU reference of the Aura Glass fragment shader (LiveRenderer/Renderer.mm, kShaderSrc).

A line-for-line numpy port of the rounded-rectangle path of `auraGlassPixel` (the path used by the
Dock, folders, notifications, Control Centre and the other system hosts). The Lock Screen glyph-mask
path and the cover-sheet path are not ported: nothing in this build routes to them.

Used for two things:
  * preview pictures of a setting without a phone (tools/preview/make_samples.py);
  * a second opinion on shader edits (the Metal A/B test on CI is the proof, this is the explanation).

Coordinates follow Metal: origin top-left, +y down, texel centres at +0.5.
"""
from dataclasses import dataclass, field

import numpy as np

F = np.float32


@dataclass
class Uniforms:
    radius: float            # texture pixels
    bezel: float             # texture pixels
    glass_thickness: float = 18.0
    refraction_scale: float = 2.6
    refractive_index: float = 1.85
    dispersion: float = 0.0
    glare_strength: float = 0.5
    tint: tuple = (1.0, 1.0, 1.0, 0.0)
    diffusion_radius: float = 0.0
    control_center_optics: bool = False
    dock_optics: bool = False
    open_folder_optics: bool = False
    backdrop_zoom: float = 1.0
    extra: dict = field(default_factory=dict)


K_DOCK_LENS_FALLOFF_START = 0.20
K_DOCK_SPECULAR_RIM_RANGE = 0.18
K_DOCK_CENTER_TRANSMISSION_GAMMA = 0.80
K_OPEN_FOLDER_RIM_LIFT = 0.14
K_OPEN_FOLDER_RIM_LIFT_RANGE = 0.55
LUMA = np.array([0.2126, 0.7152, 0.0722], dtype=F)


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def mix(a, b, t):
    return a + (b - a) * t


def surface_convex_squircle(x):
    return np.power(1.0 - np.power(1.0 - x, 4.0), 0.25)


def raw_refraction(br, gt, bw, eta):
    x = np.clip(br, 0.05, 0.95)
    y = surface_convex_squircle(x)
    y2 = surface_convex_squircle(x + 0.001)
    d = (y2 - y) / 0.001
    m = np.sqrt(d * d + 1.0)
    nx, ny = -d / m, -1.0 / m
    # refractRay(normal, eta)
    cos_i = -ny
    k = 1.0 - eta * eta * (1.0 - cos_i * cos_i)
    sq = np.sqrt(np.maximum(k, 0.0))
    rx = np.where(k < 0.0, 0.0, -(eta * cos_i + sq) * nx)
    ry = np.where(k < 0.0, 0.0, eta - (eta * cos_i + sq) * ny)
    bad = (np.sqrt(rx * rx + ry * ry) < 0.0001) | (np.abs(ry) < 0.0001)
    safe_ry = np.where(bad, 1.0, ry)
    return np.where(bad, 0.0, rx * (y * bw + gt) / safe_ry)


def displacement_at_ratio(br, gt, bw, eta):
    peak = raw_refraction(np.asarray(0.05, dtype=F), gt, bw, eta)
    if abs(float(peak)) < 0.0001:
        return np.zeros_like(br)
    raw = raw_refraction(br, gt, bw, eta)
    return (raw / peak) * (1.0 - smoothstep(0.0, 1.0, br))


def fresnel_at_ratio(br, refractive_index):
    x = np.clip(br, 0.02, 0.98)
    y0 = surface_convex_squircle(np.maximum(0.001, x - 0.001))
    y1 = surface_convex_squircle(np.minimum(0.999, x + 0.001))
    slope = (y1 - y0) / 0.002
    cos_theta = 1.0 / np.sqrt(1.0 + slope * slope)
    f0_base = (refractive_index - 1.0) / (refractive_index + 1.0)
    f0 = f0_base * f0_base
    grazing = np.power(1.0 - np.clip(cos_theta, 0.0, 1.0), 5.0)
    fresnel = f0 + (1.0 - f0) * grazing
    return fresnel * (1.0 - smoothstep(0.0, 1.0, br))


def sample_linear(tex, u, v):
    """filter::linear, address::clamp_to_edge. tex is (H, W, C); u, v are normalised."""
    h, w = tex.shape[:2]
    x = np.clip(u * w - 0.5, 0.0, w - 1.0)
    y = np.clip(v * h - 0.5, 0.0, h - 1.0)
    x0 = np.floor(x).astype(np.int32)
    y0 = np.floor(y).astype(np.int32)
    x1 = np.minimum(x0 + 1, w - 1)
    y1 = np.minimum(y0 + 1, h - 1)
    fx = (x - x0)[..., None].astype(F)
    fy = (y - y0)[..., None].astype(F)
    top = tex[y0, x0] * (1.0 - fx) + tex[y0, x1] * fx
    bottom = tex[y1, x0] * (1.0 - fx) + tex[y1, x1] * fx
    return top * (1.0 - fy) + bottom * fy


def sample_diffused(tex, u, v, radius):
    """sampleDiffusedBackdrop: centre 0.44 + four neighbours 0.14, `radius` is per pixel."""
    h, w = tex.shape[:2]
    centre = sample_linear(tex, u, v)
    total = np.full(u.shape + (1,), 0.44, dtype=F)
    acc = centre * 0.44
    for ox, oy in ((-1.0, 0.0), (1.0, 0.0), (0.0, -1.0), (0.0, 1.0)):
        n = sample_linear(tex, u + ox * radius / w, v + oy * radius / h)
        acc = acc + n * 0.14
        total = total + 0.14
    out = acc / total
    return np.where((radius <= 0.0)[..., None], centre, out)


def shape_fields(width, height, radius):
    """Signed distance, inward distance, outward normal and edge opacity for the lens outline.

    Returns (signed_distance, dist_from_side, dir_x, dir_y, edge_opacity, radius_used).
    """
    fw, fh = float(width), float(height)
    shortest = min(fw, fh)
    r = float(np.clip(radius, 0.0, shortest * 0.5))
    ys, xs = np.mgrid[0:height, 0:width]
    px = xs.astype(F) + 0.5
    py = ys.astype(F) + 0.5
    hx, hy = fw * 0.5, fh * 0.5
    p_x, p_y = px - hx, py - hy
    continuous = not (r >= shortest * 0.49 or r < 0.5)
    if not continuous:
        core_x, core_y = max(hx - r, 0.0), max(hy - r, 0.0)
        qx, qy = np.abs(p_x) - core_x, np.abs(p_y) - core_y
        sd = np.sqrt(np.maximum(qx, 0.0) ** 2 + np.maximum(qy, 0.0) ** 2) + np.minimum(np.maximum(qx, qy), 0.0) - r
    else:
        ext_x, ext_y = min(r * 1.528, hx), min(r * 1.528, hy)
        core_x, core_y = max(hx - ext_x, 0.0), max(hy - ext_y, 0.0)
        qx, qy = np.abs(p_x) - core_x, np.abs(p_y) - core_y
        cx, cy = np.maximum(qx, 0.0), np.maximum(qy, 0.0)
        nx, ny = cx / max(ext_x, 0.001), cy / max(ext_y, 0.001)
        sx, sy = nx * nx, ny * ny
        super_len = np.sqrt(np.sqrt(sx * sx + sy * sy))
        inside = (qx <= 0.0) & (qy <= 0.0)
        sd = np.where(inside, -np.minimum(hx - np.abs(p_x), hy - np.abs(p_y)), (super_len - 1.0) * min(ext_x, ext_y))
    dist = np.maximum(0.0, -sd)
    cdx, cdy = np.maximum(np.abs(p_x) - core_x, 0.0), np.maximum(np.abs(p_y) - core_y, 0.0)
    corner = continuous & (cdx > 0.0) & (cdy > 0.0)
    ncx, ncy = np.clip(p_x, -core_x, core_x), np.clip(p_y, -core_y, core_y)
    ndx = np.where(corner, np.sign(p_x) * cdx ** 3, p_x - ncx)
    ndy = np.where(corner, np.sign(p_y) * cdy ** 3, p_y - ncy)
    nlen = np.sqrt(ndx * ndx + ndy * ndy)
    d_l, d_r, d_t, d_b = px, fw - px, py, fh - py
    dm = np.minimum(np.minimum(d_l, d_r), np.minimum(d_t, d_b))
    fx = np.where((d_l < d_r) & (d_l == dm), -1.0, np.where((d_r <= d_l) & (d_r == dm), 1.0, 0.0))
    fy = np.where((d_t < d_b) & (d_t == dm), -1.0, np.where((d_b <= d_t) & (d_b == dm), 1.0, 0.0))
    ok = nlen > 0.001
    safe = np.where(ok, nlen, 1.0)
    dir_x = np.where(ok, ndx / safe, fx).astype(F)
    dir_y = np.where(ok, ndy / safe, fy).astype(F)
    edge = np.clip(1.0 - np.maximum(0.0, sd), 0.0, 1.0)
    return sd.astype(F), dist.astype(F), dir_x, dir_y, edge.astype(F), r


def shade(src, u: Uniforms):
    """Run the fragment shader over a whole texture. src: (H, W, 4) float32 RGBA in 0..1.

    Returns (H, W, 4): rgb plus the edge opacity the shader writes as alpha.
    """
    src = src.astype(F)
    h, w = src.shape[:2]
    shortest = float(min(w, h))
    sd, dist, dir_x, dir_y, edge, r = shape_fields(w, h, u.radius)
    bezel = float(u.bezel)
    eta = 1.0 / u.refractive_index
    ys, xs = np.mgrid[0:h, 0:w]
    px = xs.astype(F) + 0.5
    py = ys.astype(F) + 0.5
    cap_u, cap_v = px / w, py / h
    tint_rgb = np.array(u.tint[:3], dtype=F)
    tint_a = float(u.tint[3])

    passthrough = sd > 1.0
    flat_mask = (not u.control_center_optics) and (not u.dock_optics) and (r < shortest * 0.45)
    flat = (dist >= bezel) if flat_mask else np.zeros_like(passthrough)

    bezel_ratio = np.clip(dist / bezel, 0.0, 1.0)
    norm_disp = np.where(dist < bezel, displacement_at_ratio(bezel_ratio, u.glass_thickness, bezel, eta), 0.0)
    dock_edge = (1.0 - smoothstep(K_DOCK_LENS_FALLOFF_START, 1.0, bezel_ratio)) if u.dock_optics else np.zeros_like(bezel_ratio)
    if u.dock_optics:
        norm_disp = norm_disp * dock_edge
    disp_x = -dir_x * norm_disp * bezel * u.refraction_scale * edge
    disp_y = -dir_y * norm_disp * bezel * u.refraction_scale * edge

    zoom = max(u.backdrop_zoom, 0.01)
    g_u = np.clip(0.5 + ((px + disp_x) / w - 0.5) / zoom, 0.0, 1.0)
    g_v = np.clip(0.5 + ((py + disp_y) / h - 0.5) / zoom, 0.0, 1.0)
    if u.control_center_optics:
        diffusion = u.diffusion_radius * mix(0.45, 1.0, bezel_ratio)
    else:
        diffusion = u.diffusion_radius * dock_edge
    bg = sample_diffused(src, g_u, g_v, diffusion) if u.diffusion_radius > 0.0 else sample_linear(src, g_u, g_v)

    rgb = bg[..., :3]
    if u.open_folder_optics:
        e = (1.0 - smoothstep(0.0, K_OPEN_FOLDER_RIM_LIFT_RANGE, bezel_ratio))[..., None]
        c = np.clip(rgb, 0.0, 1.0)
        rgb = rgb + K_OPEN_FOLDER_RIM_LIFT * e * edge[..., None] * c * (1.0 - c)
    if u.dock_optics:
        centre = smoothstep(0.15, 1.0, bezel_ratio)[..., None]
        rgb = mix(rgb, np.power(np.clip(rgb, 0.0, 1.0), K_DOCK_CENTER_TRANSMISSION_GAMMA), centre)
    if u.control_center_optics:
        luma = (rgb @ LUMA)[..., None]
        lift = 0.14 * (1.0 - smoothstep(0.35, 0.70, luma))
        rgb = np.clip(luma + (rgb - luma) * 1.38 + lift, 0.0, 1.0)
        rim_width = float(np.clip(shortest * 0.032, 0.75, 2.2))
        rim_depth = dist / rim_width
        light = np.maximum(0.0, dir_x * -0.60 + dir_y * -0.80)
        inner = smoothstep(0.0, 0.46, rim_depth) * (1.0 - smoothstep(0.48, 1.0, rim_depth))
        rgb = rgb * (1.0 - inner * mix(0.20, 0.09, light) * edge)[..., None]
        falloff = 1.0 - np.clip(rim_depth, 0.0, 1.0)
        spec = (falloff * falloff * light * 0.30 * edge)[..., None]
        rgb = mix(rgb, 1.0, spec)
    rgb = mix(rgb, tint_rgb, tint_a)
    fresnel = fresnel_at_ratio(bezel_ratio, u.refractive_index) * edge
    lum = rgb @ LUMA
    glare = np.clip(fresnel * 0.70 * mix(0.40, 1.0, lum), 0.0, 0.18) * float(np.clip(u.glare_strength, 0.0, 1.0))
    if u.dock_optics:
        facing = np.clip(dir_x * -0.6 + dir_y * -0.8, 0.0, 1.0)
        rim = 1.0 - smoothstep(0.0, K_DOCK_SPECULAR_RIM_RANGE, bezel_ratio)
        glare = glare * mix(0.45, 1.0, facing * facing) * rim
    rgb = 1.0 - (1.0 - rgb) * (1.0 - glare[..., None])
    out = np.concatenate([rgb, edge[..., None]], axis=-1)

    plain = sample_linear(src, cap_u, cap_v)
    flat_out = plain.copy()
    flat_out[..., :3] = mix(plain[..., :3], tint_rgb, tint_a)
    out = np.where(flat[..., None], flat_out, out)
    out = np.where(passthrough[..., None], plain, out)
    return out.astype(F)


def hex_rgba(text):
    """'#RRGGBBAA' or '#RRGGBB' as in LGHostRegistry.h."""
    s = text.strip().lstrip("#")
    v = int(s, 16)
    if len(s) == 6:
        return ((v >> 16) & 255) / 255.0, ((v >> 8) & 255) / 255.0, (v & 255) / 255.0, 1.0
    return ((v >> 24) & 255) / 255.0, ((v >> 16) & 255) / 255.0, ((v >> 8) & 255) / 255.0, (v & 255) / 255.0
