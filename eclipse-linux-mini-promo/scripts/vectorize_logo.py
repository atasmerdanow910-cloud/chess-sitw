"""Trace the provided raster logo into a clean SVG without altering its shape.

Input : assets/logo-source.jpg  (green mark on a black JPEG background)
Output: assets/logo.svg          (same contour, flat colour, transparent background)

How the edge is located
  * The JPEG keys the background to pure black; every edge of the mark carries a
    thin light halo (anti-aliased pixels that were once composited on white).
    The black/halo step is sharp, so the outline is taken there (luminance > 30
    after a 0.8 px blur) and moved 1.2 px inwards - where the halo profile says
    the 50 % edge actually is.
  * Toward the two sharp tips of the crescent the dark gap becomes thinner than
    the halo, so the JPEG no longer shows where the tip ends. There the two
    edges of the crescent are extended along their own curvature (quadratic fit
    over the clean 25-130 px before the tip) until they meet, as in the source.
  * The bitmap (x4 resolution) is traced with potrace; coordinates are mapped back
    to source pixels and the viewBox is the mark's own bounding box.
No scaling, stretching or redrawing is applied: the contour follows the source.
Run:  python3 scripts/vectorize_logo.py [assets/logo-source.jpg] [assets/logo.svg]
"""
import os, re, subprocess, sys, tempfile
import numpy as np
from PIL import Image
from scipy import ndimage

SRC = sys.argv[1] if len(sys.argv) > 1 else "assets/logo-source.jpg"
OUT = sys.argv[2] if len(sys.argv) > 2 else "assets/logo.svg"
UP, THRESH, INSET = 4, 30.0, 1.2
COLOR = "#234d30"                                  # median colour of the solid green

a = np.asarray(Image.open(SRC).convert("RGB")).astype(np.float32)
lum = 0.299 * a[..., 0] + 0.587 * a[..., 1] + 0.114 * a[..., 2]
H, W = lum.shape
field = ndimage.zoom(ndimage.gaussian_filter(lum, 0.8), UP, order=3)
mark = ndimage.distance_transform_edt(field > THRESH) > INSET * UP

def keep_big(mask, min_px):
    lab, n = ndimage.label(mask)
    sizes = ndimage.sum(mask, lab, range(1, n + 1))
    return np.isin(lab, 1 + np.nonzero(sizes >= min_px)[0])

mark = keep_big(mark, 4000)                        # stray specks
mark |= ~keep_big(~mark, 4000)                     # pin-holes

# ---- crescent tips -----------------------------------------------------------
cres = ~mark
lab, _ = ndimage.label(cres)
cres = lab == lab[H * UP // 2, int(W * 0.2) * UP]  # the dark crescent itself

def fix_tip(cres, top):
    ys, xs = np.nonzero(cres)
    rows = ys < H * UP // 2 if top else ys >= H * UP // 2
    xs_t = xs[rows]
    x_end = xs_t.max()                              # last dark column near this tip
    cols = np.arange(x_end - 130 * UP, x_end - 25 * UP)
    up, lo = [], []
    for x in cols:
        yy = np.nonzero(cres[:, x])[0]
        yy = yy[yy < H * UP // 2] if top else yy[yy >= H * UP // 2]
        # near the tip the wedge is one run of pixels: first/last row of that run
        if top:
            run_end = yy.max(); run = yy[yy > run_end - 400 * UP]
            run = run[np.r_[True, np.diff(run) == 1][::-1].cumprod()[::-1].astype(bool)] if len(run) else run
        else:
            run_start = yy.min(); run = yy[yy < run_start + 400 * UP]
            run = run[np.r_[np.diff(run) == 1, True].cumprod().astype(bool)] if len(run) else run
        up.append(run.min()); lo.append(run.max() + 1)
    up, lo = np.array(up, float), np.array(lo, float)
    pu, pl = np.polyfit(cols, up, 2), np.polyfit(cols, lo, 2)
    xx = np.arange(x_end - 25 * UP, x_end + 80 * UP)
    yu, yl = np.polyval(pu, xx), np.polyval(pl, xx)
    meet = np.nonzero(yl - yu <= 0)[0]
    x_tip = xx[meet[0]] if len(meet) else xx[-1]
    for x, u, l in zip(xx, yu, yl):
        if x >= x_tip: break
        cres[int(np.ceil(u)):int(np.floor(l)), x] = True
    print(f"  {'top' if top else 'bottom'} tip: dark gap ended at x={x_end/UP:.1f}, "
          f"edges meet at x={x_tip/UP:.1f}, y={np.polyval(pu, x_tip)/UP:.1f} (source px)")
    return cres

cres = fix_tip(cres, True)
cres = fix_tip(cres, False)
mark &= ~cres

ys, xs = np.nonzero(mark)
x0, x1, y0, y1 = xs.min(), xs.max() + 1, ys.min(), ys.max() + 1
w, h = (x1 - x0) / UP, (y1 - y0) / UP
print(f"  bounding box: {w:.2f} x {h:.2f} source px (aspect {w/h:.4f})")

with tempfile.TemporaryDirectory() as td:
    pbm, svg = os.path.join(td, "logo.pbm"), os.path.join(td, "logo.svg")
    Image.fromarray(np.where(mark, 0, 255).astype(np.uint8), "L").convert("1").save(pbm)
    subprocess.run(["potrace", pbm, "-b", "svg", "-o", svg, "--flat", "-t", "50",
                    "-a", "1.0", "-O", "0.4", "-u", "10"], check=True)
    traced = open(svg).read()

path = " ".join(re.search(r'<path d="([^"]+)"', traced, re.S).group(1).split())
tx, ty, sx, sy = map(float, re.search(
    r'transform="translate\(([-\d.]+),([-\d.]+)\) scale\(([-\d.]+),([-\d.]+)\)"', traced).groups())
k = 1.0 / UP
open(OUT, "w").write(
    f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{x0/UP:.2f} {y0/UP:.2f} {w:.2f} {h:.2f}" '
    f'width="{w:.2f}" height="{h:.2f}">\n  <title>Eclipse Linux Mini</title>\n'
    f'  <g transform="matrix({sx*k:.6g} 0 0 {sy*k:.6g} {tx*k:.6g} {ty*k:.6g})">\n'
    f'    <path fill="{COLOR}" d="{path}"/>\n  </g>\n</svg>\n')
print("  wrote", OUT, f"({os.path.getsize(OUT)/1024:.1f} KiB)")
