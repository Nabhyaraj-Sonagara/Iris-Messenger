#!/usr/bin/env python3
"""Draws LanLink's app icon and writes the AppIcon.appiconset PNGs plus
Contents.json. Also writes the two layers (background and glyph) to
design/icon/ so the icon can be rebuilt in Apple's Icon Composer for the
full macOS 26 Liquid Glass treatment.

The mark: two overlapping speech bubbles of frosted glass on a deep blue
squircle. Run once by hand; the PNGs are committed. Needs Pillow."""
import json, os, sys
from PIL import Image, ImageDraw, ImageFilter, ImageChops

ROOT = os.path.join(os.path.dirname(__file__), "..")
OUT = os.path.join(ROOT, "LanLink", "Resources", "Assets.xcassets", "AppIcon.appiconset")
LAYERS = os.path.join(ROOT, "design", "icon")
SS = 4                       # supersampling factor
MASTER = 1024
S = MASTER * SS
BODY_INSET = 100 * SS        # macOS icon grid: 824 px body on a 1024 canvas
CORNER = 185 * SS            # the grid's corner radius


def vertical_gradient(size, top, bottom):
    w, h = size
    column = Image.new("RGBA", (1, h))
    for y in range(h):
        t = y / (h - 1)
        column.putpixel((0, y), tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(4)))
    return column.resize((w, h))


def clip(image, mask):
    """`image` with its alpha limited by `mask` (no darkening at the edges)."""
    out = image.copy()
    out.putalpha(ImageChops.multiply(image.split()[3], mask))
    return out


def bubble_mask(cx, cy, w, h, tail_side):
    """A rounded speech bubble with a small tail at the bottom corner."""
    m = Image.new("L", (S, S), 0)
    d = ImageDraw.Draw(m)
    r = h * 0.5
    d.rounded_rectangle((cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2), radius=r, fill=255)
    bx = cx - w * 0.30 if tail_side == "left" else cx + w * 0.30
    by = cy + h / 2
    sign = -1 if tail_side == "left" else 1
    d.polygon([(bx - sign * 46 * SS, by - 40 * SS),
               (bx + sign * 26 * SS, by + 40 * SS),
               (bx + sign * 44 * SS, by - 50 * SS)], fill=255)
    return m


def background():
    box = (BODY_INSET, BODY_INSET, S - BODY_INSET, S - BODY_INSET)
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle(box, radius=CORNER, fill=255)
    grad = vertical_gradient((S, S), (88, 176, 255, 255), (22, 74, 226, 255))
    # A soft light from the top, as if lit through glass.
    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(glow).ellipse((S * 0.15, -S * 0.35, S * 0.85, S * 0.45), fill=(255, 255, 255, 70))
    grad.alpha_composite(glow.filter(ImageFilter.GaussianBlur(90 * SS)))
    img = clip(grad, mask)
    # Hairline inner edge highlight.
    edge = Image.new("L", (S, S), 0)
    ImageDraw.Draw(edge).rounded_rectangle(box, radius=CORNER, outline=255, width=5 * SS)
    edge = ImageChops.multiply(edge, vertical_gradient((S, S), (150,) * 4, (0,) * 4).split()[0])
    img.alpha_composite(Image.merge("RGBA", (edge.point(lambda _: 255),) * 3 + (edge,)))
    return img, mask


def glass_bubble(mask, alpha_top, alpha_bottom, colour=(255, 255, 255)):
    fill = vertical_gradient((S, S), colour + (alpha_top,), (232, 242, 255, alpha_bottom))
    layer = clip(fill, mask)
    # Specular rim: brighter on the upper edge.
    rim = ImageChops.subtract(mask, mask.filter(ImageFilter.MinFilter(9)))
    rim = ImageChops.multiply(rim, vertical_gradient((S, S), (255,) * 4, (60,) * 4).split()[0])
    layer.alpha_composite(Image.merge("RGBA", (rim.point(lambda _: 255),) * 3 + (rim,)))
    return layer


def glyph():
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    back = bubble_mask(S * 0.425, S * 0.415, S * 0.44, S * 0.33, "left")
    front = bubble_mask(S * 0.585, S * 0.585, S * 0.44, S * 0.33, "right")
    # The back bubble, then the front bubble's shadow over it, then the front.
    img.alpha_composite(glass_bubble(back, 175, 135, (205, 238, 255)))
    shadow = Image.new("RGBA", (S, S), (6, 24, 90, 0))
    shadow.putalpha(front.point(lambda v: v * 90 // 255))
    img.alpha_composite(ImageChops.offset(shadow, 0, 16 * SS).filter(ImageFilter.GaussianBlur(24 * SS)))
    img.alpha_composite(glass_bubble(front, 250, 236))
    # Where the bubbles overlap, the back one shows through the front.
    overlap = ImageChops.multiply(back, front)
    tint = Image.new("RGBA", (S, S), (70, 150, 255, 0))
    tint.putalpha(overlap.point(lambda v: v * 150 // 255))
    img.alpha_composite(tint)
    return img


def main():
    os.makedirs(OUT, exist_ok=True)
    os.makedirs(LAYERS, exist_ok=True)
    bg, mask = background()
    fg = glyph()
    fg_clipped = clip(fg, mask)

    # macOS draws a drop shadow under icons itself only on some surfaces,
    # so bake the standard soft shadow into the master.
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    shadow.putalpha(mask.point(lambda v: v * 90 // 255))
    shadow = ImageChops.offset(shadow, 0, 10 * SS).filter(ImageFilter.GaussianBlur(14 * SS))
    master = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    master.alpha_composite(shadow)
    master.alpha_composite(bg)
    master.alpha_composite(fg_clipped)
    master = master.resize((MASTER, MASTER), Image.LANCZOS)

    bg.resize((MASTER, MASTER), Image.LANCZOS).save(os.path.join(LAYERS, "background.png"))
    fg.resize((MASTER, MASTER), Image.LANCZOS).save(os.path.join(LAYERS, "glyph.png"))
    master.save(os.path.join(LAYERS, "icon-1024.png"))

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
