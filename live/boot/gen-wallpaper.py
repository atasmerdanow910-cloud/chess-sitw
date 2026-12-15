#!/usr/bin/env python3
"""Background of the live medium's boot menu (Limine): the dark brown of the
logo's dark variant, and the logo, small, below the middle of the screen.

Limine centres this picture (wallpaper_style: centered) on a backdrop of the
same colour. It centres the list of entries too (higher when "Advanced
options" is open) and keeps the help text at the top and the comment and the
countdown at the bottom; the logo sits between the list and the comment on
screens from 1024x768 to 2560x1440 (the menu pictures of live/tests show it).

    python3 live/boot/gen-wallpaper.py      (needs Pillow)
"""
import pathlib

from PIL import Image

HERE = pathlib.Path(__file__).resolve().parent
LOGO = HERE.parent.parent / "branding" / "png" / "qxd-logo-dark-1000.png"
SIZE = (1024, 768)
BACKDROP = (0x14, 0x0F, 0x0C)  # also "backdrop:" in live/mklive.sh
LOGO_WIDTH = 220
LOGO_TOP = 520  # its bottom at 620 of 768

img = Image.new("RGB", SIZE, BACKDROP)
logo = Image.open(LOGO).convert("RGBA")
h = round(logo.height * LOGO_WIDTH / logo.width)
logo = logo.resize((LOGO_WIDTH, h), Image.LANCZOS)
img.paste(logo, ((SIZE[0] - LOGO_WIDTH) // 2, LOGO_TOP), logo)
img.save(HERE / "wallpaper.png", optimize=True)
print(HERE / "wallpaper.png")
