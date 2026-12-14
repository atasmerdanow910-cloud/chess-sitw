#!/usr/bin/env python3
"""Qxd Linux logo generator (flat, modest version).

The mark is the planet Mars drawn as a flat disk with a soft shadow crescent;
a short tail turns it into the letter "Q". The rest of the name ("xd") is drawn
with round-capped strokes, so no fonts are needed and the SVGs render the same
everywhere (browser, Inkscape, rsvg, boot splash).

    python3 branding/gen_logo.py
"""
import math
import pathlib

OUT = pathlib.Path(__file__).resolve().parent

R = 100            # planet radius = half the cap height
W = 20             # stroke weight of the tail and the letters
GAP = 7            # gap between the tail and the planet
MARS = "#C4532F"   # planet
SHADE = "#A9442A"  # shadow crescent
INK_LIGHT = "#2A2522"   # text on light backgrounds
INK_DARK = "#EDE6E0"    # text on dark backgrounds


def f(v):
    s = f"{v:.2f}".rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


def polar(r, deg):
    a = math.radians(deg)
    return r * math.cos(a), r * math.sin(a)


TS = polar(0.46 * R, 45)
TE = polar(1.34 * R, 45)
TAIL = f"M{f(TS[0])} {f(TS[1])}L{f(TE[0])} {f(TE[1])}"


def mark(p, ink):
    """Return (defs, body) of the Mars "Q" centred on (0, 0); p prefixes ids."""
    defs = f"""
  <clipPath id="{p}clip"><circle r="{R}"/></clipPath>
  <mask id="{p}cut" maskUnits="userSpaceOnUse" x="-200" y="-200" width="400" height="400">
    <rect x="-200" y="-200" width="400" height="400" fill="#fff"/>
    <path d="{TAIL}" stroke="#000" stroke-width="{W + 2 * GAP}" stroke-linecap="round"/>
  </mask>"""
    body = f"""
  <g mask="url(#{p}cut)">
    <circle r="{R}" fill="{SHADE}"/>
    <circle cx="-13" cy="-13" r="{R}" fill="{MARS}" clip-path="url(#{p}clip)"/>
  </g>
  <path d="{TAIL}" stroke="{ink}" stroke-width="{W}" stroke-linecap="round"/>"""
    return defs, body


def xd(x0, base, xh, cap, w):
    h = w / 2
    top = base - xh
    xw = 0.84 * xh
    x = (f"M{f(x0 + h)} {f(top + h)}L{f(x0 + xw - h)} {f(base - h)}"
         f"M{f(x0 + xw - h)} {f(top + h)}L{f(x0 + h)} {f(base - h)}")
    br = xh / 2
    bcx = x0 + xw + 0.22 * xh + br
    bcy = base - br
    rr = br - h
    stem = bcx + rr
    d = (f"M{f(bcx - rr)} {f(bcy)}a{f(rr)} {f(rr)} 0 1 0 {f(2 * rr)} 0"
         f"a{f(rr)} {f(rr)} 0 1 0 {f(-2 * rr)} 0"
         f"M{f(stem)} {f(base - cap + h)}V{f(base - h)}")
    return x + d, stem + h


def svg(view, defs, body):
    x, y, w, h = view
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{f(x)} {f(y)} {f(w)} {f(h)}" '
        f'width="{f(w)}" height="{f(h)}" role="img" aria-label="Qxd Linux">\n'
        f"<title>Qxd Linux</title>\n<defs>{defs}\n</defs>\n"
        f'<g fill="none">{body}\n</g>\n</svg>\n'
    )


def lockup(p, ink):
    defs, body = mark(p, ink)
    cap = 2 * R
    letters, right = xd(R + 36, R, 0.66 * cap, cap, W)
    body += (f'\n  <path d="{letters}" stroke="{ink}" stroke-width="{W}" '
             f'stroke-linecap="round" stroke-linejoin="round"/>')
    m = 24
    bottom = max(R, TE[1] + W / 2)
    return svg((-R - m, -R - m, right + m + R + m, bottom + m + R + m), defs, body)


def icon(p, ink):
    defs, body = mark(p, ink)
    x0, x1 = -R, TE[0] + W / 2
    y0, y1 = -R, TE[1] + W / 2
    s = max(x1 - x0, y1 - y0) + 2 * 18
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    return svg((cx - s / 2, cy - s / 2, s, s), defs, body)


def main():
    files = {
        "qxd-logo-light.svg": lockup("ll", INK_LIGHT),
        "qxd-logo-dark.svg": lockup("ld", INK_DARK),
        "qxd-icon-light.svg": icon("il", INK_LIGHT),
        "qxd-icon-dark.svg": icon("id", INK_DARK),
    }
    for name, text in files.items():
        (OUT / name).write_text(text)
        print("wrote", OUT / name)


if __name__ == "__main__":
    main()
