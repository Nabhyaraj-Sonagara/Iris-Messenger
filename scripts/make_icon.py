#!/usr/bin/env python3
"""Renders Iris's app icon from the design system's three layers and
writes the AppIcon.appiconset PNGs, Contents.json and a 1024 px master.

The layers (design/icon/icon-layer-*.svg, square and unmasked, for Icon
Composer):
  0  a flat #f4f2fb field
  1  three spectrum bands, prism-rose, prism-amber and prism-aqua,
     84 units wide, centred on (512, 700) with radii 338, 238 and 138
  2  the accent disc at the rainbow's foot, radius 52

For the asset catalog the layers are scaled onto the macOS icon grid
(an 824 px rounded square with 185 px corners, 100 px in from each
edge) with the standard drop shadow. Nothing else is baked in.
Run once by hand; the PNGs are committed. Needs Pillow and NumPy."""
import json, os, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.join(os.path.dirname(__file__), "..")
OUT = os.path.join(ROOT, "Iris", "Resources", "Assets.xcassets", "AppIcon.appiconset")
MASTER_DIR = os.path.join(ROOT, "design", "icon")
SS = 4                       # supersampling
N = 1024 * SS
INSET, CORNER = 100 * SS, 185 * SS
BODY = N - 2 * INSET         # 824 px on the 1024 grid

BACKGROUND = (0xf4, 0xf2, 0xfb)
BANDS = [(338, (0xf0, 0x7a, 0x93)), (238, (0xf2, 0xa9, 0x3b)), (138, (0x3f, 0xbf, 0xc4))]
BAND_WIDTH = 84
FOOT = (512, 700)
DOT = (52, (0x5a, 0x3f, 0xd6))


def layer_to_body(value):
    """Maps a coordinate in the 1024-unit layer space onto the icon body."""
    return INSET + value / 1024 * BODY


def art():
    yy, xx = np.mgrid[0:N, 0:N].astype(np.float32)
    scale = BODY / 1024
    cx, cy = layer_to_body(FOOT[0]), layer_to_body(FOOT[1])
    r = np.hypot(xx - cx, yy - cy)
    upper = yy <= cy                      # the arcs are the upper half circles
    rgba = np.empty((N, N, 4), np.uint8)
    rgba[...] = (*BACKGROUND, 255)
    for radius, colour in BANDS:
        rgba[(np.abs(r - radius * scale) <= BAND_WIDTH / 2 * scale) & upper] = (*colour, 255)
    radius, colour = DOT
    rgba[r <= radius * scale] = (*colour, 255)
    return Image.fromarray(rgba, "RGBA")


def body_mask():
    mask = Image.new("L", (N, N), 0)
    ImageDraw.Draw(mask).rounded_rectangle((INSET, INSET, N - INSET, N - INSET), radius=CORNER, fill=255)
    return mask


def main():
    os.makedirs(OUT, exist_ok=True)
    os.makedirs(MASTER_DIR, exist_ok=True)

    mask = body_mask()
    icon = art()
    icon.putalpha(mask)

    shadow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    shadow.putalpha(mask.point(lambda v: v * 70 // 255))
    shadow = shadow.transform(shadow.size, Image.AFFINE, (1, 0, 0, 0, 1, -10 * SS)).filter(ImageFilter.GaussianBlur(12 * SS))
    master = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    master.alpha_composite(shadow)
    master.alpha_composite(icon)
    # A hairline edge so the pale icon holds on a pale desktop.
    edge = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    ImageDraw.Draw(edge).rounded_rectangle((INSET, INSET, N - INSET, N - INSET), radius=CORNER,
                                           outline=(17, 19, 26, 26), width=2 * SS)
    master.alpha_composite(edge)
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
