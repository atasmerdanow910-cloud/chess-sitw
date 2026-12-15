#!/usr/bin/env python3
"""Background of the boot menu (Limine) of both Qxd Linux images: deep space,
stars, and the Qxd planet glowing between the title and the list of entries.

Limine centres the picture (wallpaper_style: centered) on a backdrop of the
same black, so on screens smaller than 1920x1200 it shows the middle of it.
It keeps the title and the key help at the top, centres the list of entries
(higher when "Advanced" is open) and writes the comment and the countdown at
the bottom. The planet sits in the band between the title and the list on
screens from 1280x800 up; stars are dimmer where the text goes, so the
entries stay readable. The menu pictures of live/tests show the result.

    python3 live/boot/gen-wallpaper.py      (needs Pillow and numpy)
"""
import pathlib
import sys

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent.parent / "branding"))

from brand import mark_rgb, screen, space  # noqa: E402

W, H = 1920, 1200
# On a 1280x800 screen Limine shows x 320..1600, y 200..1000 of this picture;
# the band free of text there is y 165..315 of the screen.
PLANET_CENTRE = (960, 200 + 240)
PLANET_HEIGHT = 140

img = space(W, H, glow_at=PLANET_CENTRE, glow_r=260, seed=3, quiet=(380, 520, 1540, 1000))
planet = mark_rgb(PLANET_HEIGHT)
screen(img, planet, (PLANET_CENTRE[0] - planet.width // 2, PLANET_CENTRE[1] - planet.height // 2))
img.save(HERE / "wallpaper.png", optimize=True)
print(HERE / "wallpaper.png")
