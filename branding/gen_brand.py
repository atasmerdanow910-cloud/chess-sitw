#!/usr/bin/env python3
"""Qxd Linux branding from the mark in branding/source/qxd-mark.jpg.

    python3 branding/gen_brand.py

writes
    branding/png/qxd-mark-N.png   the mark on transparency, N = 16 ... 512
                                  (dark places: boot, login screen, fastfetch)
    branding/png/qxd-icon-N.png   the mark on a dark rounded square: the app
                                  icon, readable on light and dark themes
                                  (icon theme name qxd-logo, os-release LOGO)
    branding/qxd-banner.png       1600x480 banner for the README

The boot menu background is live/boot/gen-wallpaper.py (same helpers).
"""
from PIL import Image, ImageDraw

from brand import BLUE, CYAN, HERE, ICE, font, glow_text, mark_rgb, mark_rgba, screen, space

SIZES = (16, 24, 32, 48, 64, 96, 128, 256, 512)


def icons():
    out = HERE / "png"
    out.mkdir(exist_ok=True)
    for n in SIZES:
        mark_rgba(n).save(out / f"qxd-mark-{n}.png", optimize=True)
        # the badge: drawn at 4x and scaled down for smooth corners
        big = 4 * n
        badge = Image.new("RGBA", (big, big), (0, 0, 0, 0))
        mask = Image.new("L", (big, big), 0)
        ImageDraw.Draw(mask).rounded_rectangle((0, 0, big - 1, big - 1), radius=big // 5, fill=255)
        fill = space(big, big, glow_at=(big // 2, big // 2), glow_r=big * 0.75, seed=n)
        inner = mark_rgba(round(big * 0.86), pad=0.02)
        tile = fill.convert("RGBA")
        tile.alpha_composite(inner, ((big - inner.width) // 2, (big - inner.height) // 2))
        badge.paste(tile, (0, 0), mask)
        badge.convert("RGBa").resize((n, n), Image.LANCZOS).convert("RGBA").save(
            out / f"qxd-icon-{n}.png", optimize=True)


def banner():
    w, h = 1600, 480
    planet = mark_rgb(410)
    cx, cy = 330, h // 2
    img = space(w, h, glow_at=(cx, cy), glow_r=430, seed=11, quiet=(600, 120, 1560, 360))
    screen(img, planet, (cx - planet.width // 2, cy - planet.height // 2))
    glow_text(img, (640, 118), "Qxd Linux", font("InterDisplay-Bold.otf", 150))
    sub = font("Inter-Medium.otf", 40)
    glow_text(img, (646, 302), "LLVM/Clang · glibc · runit · Btrfs", sub,
              fill=tuple((a + b) // 2 for a, b in zip(ICE, CYAN)), glow=BLUE, radius=8, strength=0.5)
    img.save(HERE / "qxd-banner.png", optimize=True)


if __name__ == "__main__":
    icons()
    banner()
