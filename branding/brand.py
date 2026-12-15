"""Qxd Linux brand: the mark, the palette and the space background.

The mark is branding/source/qxd-mark.jpg: a neon ringed planet drawn as light
on black (1024x1024). Light on black needs no mask: it is composited with the
"screen" blend (what light does), and a transparent version is derived by
taking the brightest channel as alpha.

Used by branding/gen_brand.py (icons, banner) and live/boot/gen-wallpaper.py
(the boot menu background).
"""
import pathlib
import random

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = pathlib.Path(__file__).resolve().parent
SOURCE = HERE / "source" / "qxd-mark.jpg"

# Palette (sampled from the mark): neon cyan rings, deep blue glow, ice text.
CYAN = (0x3C, 0xC8, 0xFF)
BLUE = (0x1E, 0x6F, 0xD9)
ICE = (0xE8, 0xF6, 0xFF)
SPACE = (0x04, 0x06, 0x0B)

# Where the planet is in the source image (light above the JPEG noise).
MARK_BOX = (121, 230, 903, 796)

FONT_DIR = pathlib.Path("/usr/share/fonts/opentype/inter")


def font(name, size):
    return ImageFont.truetype(str(FONT_DIR / name), size)


def mark_rgb(height):
    """The mark (light on black), cropped to the planet, `height` pixels tall."""
    im = Image.open(SOURCE).convert("RGB").crop(MARK_BOX)
    w = round(im.width * height / im.height)
    return im.resize((w, height), Image.LANCZOS)


def mark_rgba(size, pad=0.04):
    """The mark on a transparent square of size x size pixels."""
    rgb = np.asarray(Image.open(SOURCE).convert("RGB")).astype(np.float64)
    alpha = rgb.max(axis=2)
    alpha[alpha < 10] = 0                      # JPEG noise in the black
    safe = np.where(alpha > 0, alpha, 1)
    colour = np.clip(rgb * 255.0 / safe[..., None], 0, 255)
    rgba = np.dstack([colour, alpha]).astype(np.uint8)
    im = Image.fromarray(rgba, "RGBA").crop(MARK_BOX)
    side = round(max(im.size) * (1 + 2 * pad))
    sq = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    sq.paste(im, ((side - im.width) // 2, (side - im.height) // 2))
    return sq.convert("RGBa").resize((size, size), Image.LANCZOS).convert("RGBA")


def screen(base, light, pos):
    """Add `light` (RGB, light on black) onto `base` at pos: the screen blend."""
    x, y = pos
    box = (x, y, x + light.width, y + light.height)
    region = np.asarray(base.crop(box)).astype(np.float64) / 255
    add = np.asarray(light).astype(np.float64) / 255
    out = 1 - (1 - region) * (1 - add)
    base.paste(Image.fromarray((out * 255 + 0.5).astype(np.uint8), "RGB"), box)


def space(w, h, glow_at=None, glow_r=0, seed=7, quiet=None):
    """Deep space: a dark gradient, a blue glow behind the planet and stars.

    quiet: a box (x0, y0, x1, y1) where stars are dimmed (text goes there).
    """
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float64)
    img = np.empty((h, w, 3))
    img[:] = SPACE
    # a faint violet-blue haze from the lower right
    d = np.hypot(xx - 0.85 * w, yy - 1.1 * h) / max(w, h)
    img += np.clip(1 - d, 0, 1)[..., None] ** 3 * np.array([10, 8, 30])
    if glow_at:
        d = np.hypot(xx - glow_at[0], yy - glow_at[1]) / glow_r
        img += np.clip(1 - d, 0, 1)[..., None] ** 2 * np.array([8, 26, 58])
    base = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), "RGB")

    rnd = random.Random(seed)
    stars = Image.new("RGB", (w, h))
    draw = ImageDraw.Draw(stars)
    for _ in range(w * h // 3500):
        x, y = rnd.randrange(w), rnd.randrange(h)
        b = rnd.choice([60, 80, 100, 130, 160, 200, 255]) * rnd.uniform(0.6, 1.0)
        if quiet and quiet[0] <= x <= quiet[2] and quiet[1] <= y <= quiet[3]:
            b *= 0.35
        tint = rnd.choice([(1, 1, 1), (0.8, 0.9, 1), (0.7, 0.85, 1), (1, 0.95, 0.85)])
        col = tuple(int(b * t) for t in tint)
        if b > 190 and rnd.random() < 0.5:
            draw.ellipse((x - 1, y - 1, x + 1, y + 1), fill=col)
        else:
            draw.point((x, y), fill=col)
    halo = stars.filter(ImageFilter.GaussianBlur(2))
    screen(base, halo, (0, 0))
    screen(base, stars, (0, 0))
    return base


def glow_text(base, xy, text, fnt, fill=ICE, glow=CYAN, radius=14, strength=0.75):
    """Text with a soft neon glow behind it."""
    layer = Image.new("RGB", base.size)
    ImageDraw.Draw(layer).text(xy, text, font=fnt, fill=tuple(int(c * strength) for c in glow))
    screen(base, layer.filter(ImageFilter.GaussianBlur(radius)), (0, 0))
    ImageDraw.Draw(base).text(xy, text, font=fnt, fill=fill)
