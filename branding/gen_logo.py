#!/usr/bin/env python3
"""Qxd Linux logo generator.

Writes the SVG logo variants next to this script. No fonts are used: the planet
Mars is the "Q", and every other glyph is built from round-capped strokes, so
the files render the same everywhere (browser, Inkscape, rsvg, boot splash).

    python3 branding/gen_logo.py
"""
import math
import pathlib
import random

OUT = pathlib.Path(__file__).resolve().parent

R = 180          # planet radius: the planet is the cap height of the "Q"
W = 46           # stroke weight of the Q tail and of the letters
GAP = 13         # transparent gap between the tail and the planet
CREAM = "#F6E7D8"
INK = "#2B1813"


def f(v):
    s = f"{v:.2f}".rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


def polar(r, deg, cx=0.0, cy=0.0):
    a = math.radians(deg)
    return cx + r * math.cos(a), cy + r * math.sin(a)


def arc(cx, cy, r, a1, a2):
    x1, y1 = polar(r, a1, cx, cy)
    x2, y2 = polar(r, a2, cx, cy)
    large = 1 if (a2 - a1) % 360 > 180 else 0
    return f"M{f(x1)} {f(y1)}A{f(r)} {f(r)} 0 {large} 1 {f(x2)} {f(y2)}"


def blob(cx, cy, radii, rot=0.0):
    """Smooth closed lumpy outline through points at equal angles."""
    n = len(radii)
    pts = [polar(r, rot + 360 * i / n, cx, cy) for i, r in enumerate(radii)]
    d = f"M{f(pts[0][0])} {f(pts[0][1])}"
    for i in range(n):
        p0, p1, p2, p3 = pts[i - 1], pts[i], pts[(i + 1) % n], pts[(i + 2) % n]
        c1 = (p1[0] + (p2[0] - p0[0]) / 6, p1[1] + (p2[1] - p0[1]) / 6)
        c2 = (p2[0] - (p3[0] - p1[0]) / 6, p2[1] - (p3[1] - p1[1]) / 6)
        d += f"C{f(c1[0])} {f(c1[1])} {f(c2[0])} {f(c2[1])} {f(p2[0])} {f(p2[1])}"
    return d + "Z"


# --- the Q tail: an orbit-like swoosh leaving the planet at the lower right ---
TS = polar(0.40 * R, 45)
TE = polar(1.36 * R, 45)
_mid = ((TS[0] + TE[0]) / 2, (TS[1] + TE[1]) / 2)
TC = polar(22, -45, *_mid)
TAIL = f"M{f(TS[0])} {f(TS[1])}Q{f(TC[0])} {f(TC[1])} {f(TE[0])} {f(TE[1])}"

MOON = polar(1.30 * R, -38)
MOON_R = 17

# surface features (planet coordinates, R = 180)
DARK_AREAS = [
    ("M-150 -40C-120 -62-82 -52-70 -22C-58 8-84 40-98 70C-110 94-140 84-152 52"
     "C-163 22-176 -18-150 -40Z", 0.42),
    ("M-62 62C-22 42 38 56 90 46C130 38 166 60 172 86C142 96 100 101 60 111"
     "C20 121-30 119-66 101C-86 91-82 73-62 62Z", 0.34),
    ("M40 -122C80 -132 120 -112 132 -82C142 -56 112 -46 86 -56C60 -66 30 -70 24 -92"
     "C20 -106 28 -116 40 -122Z", 0.30),
]
CRATERS = [(58, -38, 20), (-28, -108, 12), (112, -8, 11), (-30, 66, 15), (-122, 28, 9)]


def planet(p, tail_color, moon=True):
    """Return (defs, body) of the Mars "Q" centred on (0, 0); p prefixes every id."""
    defs = f"""
  <radialGradient id="{p}base" cx=".36" cy=".32" r=".75">
    <stop offset="0" stop-color="#F59C60"/><stop offset=".5" stop-color="#DB6331"/>
    <stop offset="1" stop-color="#BB431F"/>
  </radialGradient>
  <radialGradient id="{p}shade" cx=".34" cy=".3" r=".86">
    <stop offset="0" stop-color="#FFE6CC" stop-opacity=".38"/>
    <stop offset=".3" stop-color="#FFE6CC" stop-opacity="0"/>
    <stop offset=".62" stop-color="#1C0503" stop-opacity=".08"/>
    <stop offset=".85" stop-color="#1C0503" stop-opacity=".46"/>
    <stop offset="1" stop-color="#1C0503" stop-opacity=".72"/>
  </radialGradient>
  <linearGradient id="{p}rim" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="#FFD9B8" stop-opacity=".95"/>
    <stop offset=".45" stop-color="#FFD9B8" stop-opacity="0"/>
  </linearGradient>
  <radialGradient id="{p}moon" cx=".35" cy=".3" r=".8">
    <stop offset="0" stop-color="#E6D6C6"/><stop offset=".55" stop-color="#9E8C7F"/>
    <stop offset="1" stop-color="#504541"/>
  </radialGradient>
  <clipPath id="{p}clip"><circle r="{R}"/></clipPath>
  <filter id="{p}soft" x="-20%" y="-20%" width="140%" height="140%">
    <feGaussianBlur stdDeviation="3"/>
  </filter>
  <filter id="{p}glow" x="-30%" y="-30%" width="160%" height="160%">
    <feGaussianBlur stdDeviation="9"/>
  </filter>
  <mask id="{p}cut" maskUnits="userSpaceOnUse" x="-400" y="-400" width="800" height="800">
    <rect x="-400" y="-400" width="800" height="800" fill="#fff"/>
    <path d="{TAIL}" fill="none" stroke="#000" stroke-width="{W + 2 * GAP}" stroke-linecap="round"/>
  </mask>"""

    areas = "".join(f'<path d="{d}" opacity="{o}"/>' for d, o in DARK_AREAS)
    craters = ""
    for cx, cy, r in CRATERS:
        craters += (
            f'<circle cx="{cx}" cy="{cy}" r="{r}" fill="#5E1A0F" opacity=".26"/>'
            f'<path d="{arc(cx, cy, r * .78, 175, 285)}" stroke="#3E0E07" stroke-width="{f(r * .3)}" opacity=".28"/>'
            f'<path d="{arc(cx, cy, r * .8, -5, 105)}" stroke="#FFC7A0" stroke-width="{f(r * .16)}" opacity=".38"/>'
        )
    cap = (
        f'<g fill="#FFF6EF" filter="url(#{p}soft)" opacity=".88">'
        f'<ellipse cx="-6" cy="{-R + 24}" rx="54" ry="19"/>'
        f'<ellipse cx="-50" cy="{-R + 34}" rx="13" ry="5"/>'
        f'<ellipse cx="38" cy="{-R + 36}" rx="16" ry="5"/></g>'
    )
    canyon = (
        '<path d="M-96 6C-60 -4-20 1 20 13C50 22 76 23 102 15" stroke="#6A1C10" stroke-width="7" opacity=".55"/>'
        '<path d="M-92 11C-58 2-20 6 19 18C49 27 74 28 99 21" stroke="#FFBB8E" stroke-width="2.2" opacity=".45"/>'
    )

    body = f"""
  <g mask="url(#{p}cut)">
    <circle r="{R + 3}" fill="none" stroke="#FF6B3D" stroke-width="12" opacity=".35" filter="url(#{p}glow)"/>
    <g clip-path="url(#{p}clip)">
      <circle r="{R}" fill="url(#{p}base)"/>
      <g fill="#7A2414" filter="url(#{p}soft)">{areas}</g>
      <g fill="none" stroke-linecap="round">{canyon}{craters}</g>
      {cap}
      <circle r="{R}" fill="url(#{p}shade)"/>
    </g>
    <circle r="{R - 2}" fill="none" stroke="url(#{p}rim)" stroke-width="4"/>
  </g>
  <path d="{TAIL}" fill="none" stroke="{tail_color}" stroke-width="{W}" stroke-linecap="round"/>"""
    if moon:
        mx, my = MOON
        body += (
            f'\n  <path d="{blob(mx, my, [17, 15, 18, 16, 17.5, 14.5, 17, 15.5], rot=10)}" fill="url(#{p}moon)"/>'
            f'<circle cx="{f(mx + 5)}" cy="{f(my + 3)}" r="4" fill="#4A3E39" opacity=".55"/>'
        )
    return defs, body


def svg(view, defs, body, title):
    x, y, w, h = view
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{f(x)} {f(y)} {f(w)} {f(h)}" '
        f'width="{f(w)}" height="{f(h)}" role="img" aria-label="{title}">\n'
        f"<title>{title}</title>\n<defs>{defs}\n</defs>{body}\n</svg>\n"
    )


def stars(p, x, y, w, h, n, seed):
    rnd = random.Random(seed)
    out = []
    for _ in range(n):
        sx, sy = x + rnd.random() * w, y + rnd.random() * h
        r = rnd.choice([0.7, 0.9, 1.1, 1.4, 1.8, 2.4])
        o = rnd.uniform(0.25, 0.95)
        out.append(f'<circle cx="{f(sx)}" cy="{f(sy)}" r="{r}" opacity="{f(o)}"/>')
    return f'<g fill="#FFF4EA">{"".join(out)}</g>'


# --- letters: round-capped strokes, no fonts ---
def wordmark_xd(x0, base, xh, cap, w):
    h = w / 2
    top = base - xh
    xw = 0.86 * xh
    x = f"M{f(x0 + h)} {f(top + h)}L{f(x0 + xw - h)} {f(base - h)}M{f(x0 + xw - h)} {f(top + h)}L{f(x0 + h)} {f(base - h)}"
    br = xh / 2
    bcx = x0 + xw + 0.2 * xh + br
    bcy = base - br
    rr = br - h
    stem = bcx + rr
    d = (f"M{f(bcx - rr)} {f(bcy)}a{f(rr)} {f(rr)} 0 1 0 {f(2 * rr)} 0a{f(rr)} {f(rr)} 0 1 0 {f(-2 * rr)} 0"
         f"M{f(stem)} {f(base - cap + h)}V{f(base - h)}")
    return x + d, stem + h


def tagline(text, left, right, base, cap, sw):
    widths = {"L": .62, "I": 0, "N": .74, "U": .74, "X": .74}
    total = sum(widths[c] * cap for c in text)
    gap = (right - left - sw - total) / (len(text) - 1)
    yt, yb = base - cap + sw / 2, base - sw / 2
    x = left + sw / 2
    d = ""
    for c in text:
        wd = widths[c] * cap
        if c == "L":
            d += f"M{f(x)} {f(yt)}V{f(yb)}H{f(x + wd)}"
        elif c == "I":
            d += f"M{f(x)} {f(yt)}V{f(yb)}"
        elif c == "N":
            d += f"M{f(x)} {f(yb)}V{f(yt)}L{f(x + wd)} {f(yb)}V{f(yt)}"
        elif c == "U":
            r = wd / 2
            d += f"M{f(x)} {f(yt)}V{f(yb - r)}A{f(r)} {f(r)} 0 0 0 {f(x + wd)} {f(yb - r)}V{f(yt)}"
        elif c == "X":
            d += f"M{f(x)} {f(yt)}L{f(x + wd)} {f(yb)}M{f(x + wd)} {f(yt)}L{f(x)} {f(yb)}"
        x += wd + gap
    return d


def lockup(p, ink, with_tagline=True):
    defs, planet_body = planet(p, ink)
    base = 2 * R                      # planet centre is (0, 0): baseline at y = R
    base = R
    cap = 2 * R
    xh = 0.68 * cap
    x0 = R + 62
    letters, right = wordmark_xd(x0, base, xh, cap, W)
    body = planet_body + (
        f'\n  <path d="{letters}" fill="none" stroke="{ink}" stroke-width="{W}" '
        f'stroke-linecap="round" stroke-linejoin="round"/>'
    )
    bottom = TE[1] + W / 2
    if with_tagline:
        tb = base + 86
        body += (
            f'\n  <path d="{tagline("LINUX", x0, right, tb, 38, 9)}" fill="none" stroke="{ink}" '
            f'stroke-width="9" stroke-linecap="round" stroke-linejoin="round" opacity=".85"/>'
        )
        bottom = max(bottom, tb)
    m = 40
    left, top = -R - 14 - m, -R - 14 - m
    return svg((left, top, right + m - left, bottom + m - top), defs, body, "Qxd Linux")


def mark(p, ink):
    defs, body = planet(p, ink)
    pad = 36
    x0, y0 = -R - 14 - pad, MOON[1] - 20 - pad
    x1 = max(TE[0] + W / 2, MOON[0] + 20) + pad
    y1 = TE[1] + W / 2 + pad
    s = max(x1 - x0, y1 - min(y0, -R - 14 - pad))
    y0 = min(y0, -R - 14 - pad)
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    return svg((cx - s / 2, cy - s / 2, s, s), defs, body, "Qxd Linux")


def icon(p):
    """App icon / favicon: the mark on a rounded deep-space tile."""
    defs, body = planet(p, CREAM)
    s = 560
    x0, y0 = -s / 2 + 10, -s / 2 + 8
    defs += f"""
  <radialGradient id="{p}space" cx=".3" cy=".25" r="1">
    <stop offset="0" stop-color="#2A1638"/><stop offset=".55" stop-color="#140C1F"/>
    <stop offset="1" stop-color="#07060C"/>
  </radialGradient>
  <clipPath id="{p}tile"><rect x="{f(x0)}" y="{f(y0)}" width="{s}" height="{s}" rx="{s * .22}"/></clipPath>"""
    tile = (
        f'\n  <g clip-path="url(#{p}tile)"><rect x="{f(x0)}" y="{f(y0)}" width="{s}" height="{s}" fill="url(#{p}space)"/>'
        f"{stars(p, x0, y0, s, s, 38, 7)}</g>"
    )
    inner = f'<g transform="translate({f(-12)} {f(-6)}) scale(.86)">{body}\n  </g>'
    return svg((x0, y0, s, s), defs, tile + "\n  " + inner, "Qxd Linux")


def main():
    files = {
        "qxd-logo-dark.svg": lockup("ld", CREAM),
        "qxd-logo-light.svg": lockup("ll", INK),
        "qxd-mark-dark.svg": mark("md", CREAM),
        "qxd-mark-light.svg": mark("ml", INK),
        "qxd-icon.svg": icon("ic"),
    }
    for name, text in files.items():
        (OUT / name).write_text(text)
        print("wrote", OUT / name)


if __name__ == "__main__":
    main()
