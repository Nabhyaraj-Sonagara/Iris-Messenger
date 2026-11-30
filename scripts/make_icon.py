#!/usr/bin/env python3
"""Draws LanLink's app icon (three radar rings and a dot on a dark
gradient) and writes the AppIcon.appiconset PNGs plus Contents.json.
Run once by hand; the PNGs are committed.  Needs Pillow."""
import json, os, sys
from PIL import Image, ImageDraw, ImageFilter

OUT = os.path.join(os.path.dirname(__file__), "..", "LanLink", "Resources",
                   "Assets.xcassets", "AppIcon.appiconset")
MASTER = 1024

def master():
    img = Image.new("RGBA", (MASTER, MASTER), (0, 0, 0, 0))
    # Dark vertical gradient in a rounded square (macOS icon grid: 824 px body).
    body = Image.new("RGBA", (MASTER, MASTER))
    top, bottom = (24, 34, 64), (8, 12, 26)
    px = body.load()
    for y in range(MASTER):
        t = y / (MASTER - 1)
        c = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)) + (255,)
        for x in range(MASTER):
            px[x, y] = c
    mask = Image.new("L", (MASTER, MASTER), 0)
    inset = 100
    ImageDraw.Draw(mask).rounded_rectangle((inset, inset, MASTER - inset, MASTER - inset), radius=185, fill=255)
    img.paste(body, (0, 0), mask)
    draw = ImageDraw.Draw(img)
    cx, cy = MASTER // 2, MASTER // 2 + 20
    accent = (64, 200, 255)
    for i, r in enumerate((120, 220, 320)):
        alpha = 255 - i * 60
        draw.ellipse((cx - r, cy - r, cx + r, cy + r), outline=accent + (alpha,), width=26)
    glow = Image.new("RGBA", (MASTER, MASTER), (0, 0, 0, 0))
    ImageDraw.Draw(glow).ellipse((cx - 80, cy - 80, cx + 80, cy + 80), fill=accent + (160,))
    img.alpha_composite(glow.filter(ImageFilter.GaussianBlur(40)))
    draw.ellipse((cx - 52, cy - 52, cx + 52, cy + 52), fill=(235, 250, 255, 255))
    return img

def main():
    os.makedirs(OUT, exist_ok=True)
    base = master()
    images = []
    for size in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            px = size * scale
            name = f"icon_{size}x{size}{'@2x' if scale == 2 else ''}.png"
            base.resize((px, px), Image.LANCZOS).save(os.path.join(OUT, name))
            images.append({"idiom": "mac", "size": f"{size}x{size}", "scale": f"{scale}x", "filename": name})
    with open(os.path.join(OUT, "Contents.json"), "w") as f:
        json.dump({"images": images, "info": {"author": "xcode", "version": 1}}, f, indent=2)
    with open(os.path.join(OUT, "..", "Contents.json"), "w") as f:
        json.dump({"info": {"author": "xcode", "version": 1}}, f, indent=2)

if __name__ == "__main__":
    sys.exit(main())
