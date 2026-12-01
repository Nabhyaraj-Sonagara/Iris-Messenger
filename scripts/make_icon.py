#!/usr/bin/env python3
"""Draws Iris's app icon and writes the AppIcon.appiconset PNGs plus
Contents.json, and a 1024 px master to design/icon/.

The mark: an iris. Iris was the messenger of the Greek gods and the
goddess of the rainbow, so the iris is a full spectrum, finely striated,
around a deep glass pupil with a catchlight, on a midnight squircle.
Run once by hand; the PNGs are committed. Needs Pillow and NumPy."""
import json, os, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.join(os.path.dirname(__file__), "..")
OUT = os.path.join(ROOT, "Iris", "Resources", "Assets.xcassets", "AppIcon.appiconset")
MASTER_DIR = os.path.join(ROOT, "design", "icon")
SS = 2                      # supersampling
N = 1024 * SS
C = N / 2
INSET, CORNER = 100 * SS, 185 * SS   # macOS grid: 824 px body, 185 px corners
R_IRIS, R_PUPIL = 318 * SS, 112 * SS


def hsv_to_rgb(h, s, v):
    """Vectorised HSV → RGB, all arrays in 0…1."""
    i = np.floor(h * 6).astype(int) % 6
    f = h * 6 - np.floor(h * 6)
    p, q, t = v * (1 - s), v * (1 - f * s), v * (1 - (1 - f) * s)
    choices = [(v, t, p), (q, v, p), (p, v, t), (p, q, v), (t, p, v), (v, p, q)]
    rgb = np.zeros(h.shape + (3,))
    for k, (r, g, b) in enumerate(choices):
        m = i == k
        rgb[m, 0], rgb[m, 1], rgb[m, 2] = r[m], g[m], b[m]
    return rgb


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def to_image(rgb, alpha):
    data = np.dstack([np.clip(rgb, 0, 1) * 255, np.clip(alpha, 0, 1) * 255]).astype(np.uint8)
    return Image.fromarray(data, "RGBA")


def body_mask():
    m = Image.new("L", (N, N), 0)
    ImageDraw.Draw(m).rounded_rectangle((INSET, INSET, N - INSET, N - INSET), radius=CORNER, fill=255)
    return m


def background(yy, xx):
    # Midnight: lighter indigo at the top, near-black at the bottom, with a
    # faint violet bloom behind the iris.
    t = (yy - INSET) / (N - 2 * INSET)
    top, bottom = np.array([0.13, 0.15, 0.30]), np.array([0.02, 0.025, 0.06])
    rgb = top * (1 - t[..., None]) + bottom * t[..., None]
    d = np.hypot(xx - C, yy - C) / (N * 0.5)
    rgb += np.array([0.10, 0.06, 0.20]) * np.exp(-(d / 0.55) ** 2)[..., None]
    return rgb


def iris(yy, xx):
    dx, dy = xx - C, yy - C
    r = np.hypot(dx, dy)
    theta = np.arctan2(dy, dx)
    rn = np.clip((r - R_PUPIL) / (R_IRIS - R_PUPIL), 0, 1)   # 0 at pupil, 1 at limbus

    # Full spectrum around the ring, starting warm at the top.
    hue = ((theta / (2 * np.pi)) + 0.80) % 1.0
    # Fibres: many fine radial striations with irregular phase.
    rng = np.random.default_rng(7)
    fibres = np.zeros_like(theta)
    for freq, amp in ((180, 0.045), (97, 0.04), (53, 0.035), (23, 0.03)):
        phase = rng.uniform(0, 2 * np.pi)
        fibres += amp * np.sin(theta * freq + phase + 2.2 * rn * rng.uniform(-1, 1))
    hue = (hue + 0.015 * fibres) % 1.0
    sat = np.clip(0.38 + 0.30 * rn + 0.5 * fibres, 0, 1)
    # Bright collarette near the pupil, darker towards the rim.
    val = 1.0 - 0.22 * rn ** 1.6 + 0.6 * fibres
    val *= 1 - 0.22 * smoothstep(-0.2, 1.0, dy / R_IRIS)        # lit from above
    val += 0.10 * np.exp(-((rn - 0.18) / 0.08) ** 2)          # collarette ridge
    val *= 1 - 0.65 * smoothstep(0.86, 1.0, rn)                # limbal ring
    rgb = hsv_to_rgb(hue, sat, np.clip(val, 0, 1))
    alpha = 1 - smoothstep(R_IRIS - 2.5 * SS, R_IRIS + 2.5 * SS, r)

    # Pupil: deep blue-black glass with a soft edge.
    pupil = 1 - smoothstep(R_PUPIL - 3 * SS, R_PUPIL + 3 * SS, r)
    pupil_rgb = np.array([0.02, 0.03, 0.07]) + np.array([0.05, 0.07, 0.16]) * smoothstep(R_PUPIL, 0, r)[..., None] * 0.4
    rgb = rgb * (1 - pupil[..., None]) + pupil_rgb * pupil[..., None]
    rim_glow = np.exp(-((r - R_PUPIL) / (10 * SS)) ** 2) * (r < R_PUPIL)
    rgb = rgb + 0.25 * rim_glow[..., None] * hsv_to_rgb(hue, np.full_like(hue, 0.6), np.ones_like(hue))

    # Glass dome: light falls from the top-left across the whole eye.
    sheen = np.clip(1 - np.hypot((dx + 0.35 * R_IRIS) / (1.1 * R_IRIS), (dy + 0.55 * R_IRIS) / (0.75 * R_IRIS)), 0, 1)
    rgb = rgb + 0.22 * sheen[..., None] ** 1.5
    return rgb, alpha


def catchlight():
    layer = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    # Main window reflection, top left of the pupil, and a small one opposite.
    x, y = C - 62 * SS, C - 66 * SS
    d.ellipse((x - 34 * SS, y - 26 * SS, x + 34 * SS, y + 26 * SS), fill=(255, 255, 255, 225))
    x2, y2 = C + 56 * SS, C + 52 * SS
    d.ellipse((x2 - 10 * SS, y2 - 10 * SS, x2 + 10 * SS, y2 + 10 * SS), fill=(255, 255, 255, 120))
    return layer.filter(ImageFilter.GaussianBlur(4 * SS))


def main():
    os.makedirs(OUT, exist_ok=True)
    os.makedirs(MASTER_DIR, exist_ok=True)
    yy, xx = np.mgrid[0:N, 0:N].astype(float)

    bg = to_image(background(yy, xx), np.ones((N, N)))
    iris_rgb, iris_alpha = iris(yy, xx)
    eye = to_image(iris_rgb, iris_alpha)

    # Spectral glow under the iris.
    glow = eye.copy().filter(ImageFilter.GaussianBlur(60 * SS))
    glow.putalpha(glow.split()[3].point(lambda v: v * 120 // 255))
    # Thin glass rim around the iris.
    rim = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    ImageDraw.Draw(rim).ellipse((C - R_IRIS - 6 * SS, C - R_IRIS - 6 * SS, C + R_IRIS + 6 * SS, C + R_IRIS + 6 * SS),
                                outline=(255, 255, 255, 46), width=3 * SS)

    art = bg.copy()
    art.alpha_composite(glow)
    art.alpha_composite(rim)
    art.alpha_composite(eye)
    art.alpha_composite(catchlight())

    # Clip to the squircle, add a hairline top highlight and the drop shadow.
    mask = body_mask()
    art.putalpha(mask)
    edge = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    ImageDraw.Draw(edge).rounded_rectangle((INSET, INSET, N - INSET, N - INSET), radius=CORNER,
                                           outline=(255, 255, 255, 40), width=2 * SS)
    fade = Image.linear_gradient("L").resize((N, N)).point(lambda v: 255 - v)
    edge.putalpha(Image.fromarray((np.asarray(edge.split()[3], float) * np.asarray(fade, float) / 255).astype(np.uint8)))
    art.alpha_composite(edge)

    shadow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    shadow.putalpha(mask.point(lambda v: v * 110 // 255))
    shadow = shadow.transform(shadow.size, Image.AFFINE, (1, 0, 0, 0, 1, -10 * SS)).filter(ImageFilter.GaussianBlur(14 * SS))
    master = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    master.alpha_composite(shadow)
    master.alpha_composite(art)
    master = master.resize((1024, 1024), Image.LANCZOS)
    master.save(os.path.join(MASTER_DIR, "icon-1024.png"))

    images = []
    for size in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            px = size * scale
            name = f"icon_{size}x{size}{'@2x' if scale == 2 else ''}.png"
            master.resize((px, px), Image.LANCZOS).save(os.path.join(OUT, name))
            images.append({"idiom": "mac", "size": f"{size}x{size}", "scale": f"{scale}x", "filename": name})
    with open(os.path.join(OUT, "Contents.json"), "w") as f:
        json.dump({"images": images, "info": {"author": "xcode", "version": 1}}, f, indent=2)


if __name__ == "__main__":
    sys.exit(main())
