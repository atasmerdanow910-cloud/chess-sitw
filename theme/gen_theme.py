#!/usr/bin/env python3
"""qxd-theme: the palette "Qxd Space" and everything made from it.

    python3 theme/gen_theme.py [OUT]        (default OUT: theme/files)

OUT becomes the tree the package installs (usr/...). It is made of
theme/src, where files ending in .in get the colours ({{name}} and the forms
below) and the rest is copied as it is, and of what is computed here: the
colour schemes of KDE and Konsole, the system-wide kdeglobals, the bars of
waybar, the Qxd planet for fastfetch in half-block characters, the
wallpapers, the pictures of the login screen and of the Plasma splash.

Colour forms in templates, for a colour `name` of PALETTE:
    {{name}}           #rrggbb               {{name.hex}}      rrggbb
    {{name.rgb}}       r,g,b                 {{name.rgb;}}     r;g;b
    {{name.ansi}}      38;2;r;g;b (SGR)      {{name.rgba:A}}   rgba(r, g, b, A) (CSS)
    {{name.hypr:AA}}   rgba(rrggbbAA) (Hyprland)
    {{name.argb:AA}}   #AArrggbb (Qt, QML)
Other values: {{logo_width}}, {{logo_height}}.

Needs Pillow and numpy (as branding/gen_brand.py). The text files it writes
are checked by theme/tests/run.sh: a palette change means running this
again and committing the result.
"""
import json
import os
import pathlib
import re
import shutil
import sys

from PIL import Image, ImageDraw

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "branding"))

from brand import BLUE, CYAN, ICE, mark_rgb, mark_rgba, screen, space  # noqa: E402

PALETTE = {
    # surfaces, darkest first
    "space": "#05070d",     # the wallpaper's black: splash, login screen
    "bg": "#0a0f1c",        # terminals, text views
    "surface": "#111829",   # windows, the tint of glass
    "overlay": "#1a2440",   # buttons, hover
    "line": "#26324f",      # borders, inactive frames
    # text
    "fg": "#d7e3f4",
    "fg_dim": "#8a9bb8",
    "ice": "#e8f6ff",       # titles, the clock (brand ICE)
    # the planet's neon
    "accent": "#3cc8ff",    # rings (brand CYAN)
    "accent2": "#1e6fd9",   # glow (brand BLUE)
    "sel_bg": "#1f4f96",
    "sel_fg": "#eef6ff",
    # the 16 colours of terminals
    "c0": "#151c2e", "c8": "#56678a",
    "c1": "#ff5c7a", "c9": "#ff8da2",
    "c2": "#4be3a3", "c10": "#84f2c6",
    "c3": "#ffc66d", "c11": "#ffdda1",
    "c4": "#4c9bff", "c12": "#86bcff",
    "c5": "#a98bff", "c13": "#c9b5ff",
    "c6": "#3cc8ff", "c14": "#8ee1ff",
    "c7": "#c3d0e3", "c15": "#eef6ff",
}

PLACEHOLDER = re.compile(
    r"\{\{([a-z0-9_]+)(?:\.(hex|rgb;?|ansi|rgba:[0-9.]+|hypr:[0-9a-f]{2}|argb:[0-9a-f]{2}))?\}\}")


def rgb(name):
    h = PALETTE[name].lstrip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def luminance(c):
    def lin(v):
        v /= 255
        return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4
    r, g, b = (lin(v) for v in c)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(a, b):
    la, lb = sorted((luminance(rgb(a)), luminance(rgb(b))), reverse=True)
    return (la + 0.05) / (lb + 0.05)


def check_palette():
    """The palette keeps to the brand and stays readable (WCAG ratios)."""
    hexed = lambda t: "#%02x%02x%02x" % t  # noqa: E731
    assert PALETTE["accent"] == hexed(CYAN) and PALETTE["accent2"] == hexed(BLUE)
    assert PALETTE["ice"] == hexed(ICE)
    need = {("fg", "bg"): 7, ("fg", "surface"): 7, ("fg_dim", "bg"): 4.5,
            ("fg_dim", "surface"): 4.5, ("sel_fg", "sel_bg"): 4.5, ("c8", "bg"): 3}
    for i in list(range(1, 8)) + list(range(9, 16)):
        need[(f"c{i}", "bg")] = 4.5
    bad = [f"{a} on {b}: {contrast(a, b):.2f} < {n}" for (a, b), n in need.items() if contrast(a, b) < n]
    if bad:
        sys.exit("palette: " + "; ".join(bad))


def render(text, values, where):
    def sub(m):
        name, form = m.group(1), m.group(2)
        if form is None and name in values:
            return str(values[name])
        if name not in PALETTE:
            raise SystemExit(f"{where}: unknown colour {{{{{name}}}}}")
        r, g, b = rgb(name)
        h = PALETTE[name].lstrip("#")
        if form is None:
            return "#" + h
        if form == "hex":
            return h
        if form == "rgb":
            return f"{r},{g},{b}"
        if form == "rgb;":
            return f"{r};{g};{b}"
        if form == "ansi":
            return f"38;2;{r};{g};{b}"
        kind, arg = form.split(":")
        if kind == "rgba":
            return f"rgba({r}, {g}, {b}, {arg})"
        if kind == "hypr":
            return f"rgba({h}{arg})"
        return f"#{arg}{h}"  # argb
    out = PLACEHOLDER.sub(sub, text)
    if "{{" in out:
        raise SystemExit(f"{where}: a placeholder is left: {out[out.index('{{'):][:40]}")
    return out


def write(out, rel, text, mode=0o644):
    p = out / rel
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(text)
    p.chmod(mode)


def link(out, rel, target):
    """A relative symbolic link at `rel` to `target`, both paths in the package."""
    p = out / rel
    p.parent.mkdir(parents=True, exist_ok=True)
    if p.is_symlink() or p.exists():
        p.unlink()
    p.symlink_to(os.path.relpath(out / target, p.parent))


# --- KDE and Konsole -----------------------------------------------------------

def triple(name):
    return ",".join(str(v) for v in rgb(name))


def mix(a, b, t):
    """Colour a moved towards b by t (0..1), as r,g,b."""
    return ",".join(str(round(x + (y - x) * t)) for x, y in zip(rgb(a), rgb(b)))


def konsole_scheme():
    lines = ["[Background]", f"Color={triple('bg')}", "",
             "[BackgroundFaint]", f"Color={triple('bg')}", "",
             "[BackgroundIntense]", f"Color={triple('surface')}", ""]
    for i in range(8):
        lines += [f"[Color{i}]", f"Color={triple(f'c{i}')}", "",
                  f"[Color{i}Faint]", f"Color={mix(f'c{i}', 'bg', 0.4)}", "",
                  f"[Color{i}Intense]", f"Color={triple(f'c{i + 8}')}", ""]
    lines += ["[Foreground]", f"Color={triple('fg')}", "",
              "[ForegroundFaint]", f"Color={triple('fg_dim')}", "",
              "[ForegroundIntense]", f"Color={triple('ice')}", "",
              "[General]", "Anchor=0.5,0.5", "Blur=true", "ColorRandomization=false",
              "Description=Qxd Space", "FillStyle=Tile", "Opacity=0.88", "Wallpaper=",
              "WallpaperFlipType=NoFlip", "WallpaperOpacity=1", ""]
    return "\n".join(lines)


def kde_groups():
    """The [Colors:*] groups of a KDE colour scheme, as text."""
    fgs = {
        "DecorationFocus": triple("accent"), "DecorationHover": triple("accent"),
        "ForegroundActive": triple("accent"), "ForegroundInactive": triple("fg_dim"),
        "ForegroundLink": triple("c4"), "ForegroundNegative": triple("c1"),
        "ForegroundNeutral": triple("c3"), "ForegroundNormal": triple("fg"),
        "ForegroundPositive": triple("c2"), "ForegroundVisited": triple("c5"),
    }
    groups = {
        "Button": ("overlay", mix("overlay", "accent2", 0.25)),
        "Complementary": ("bg", "surface"),
        "Header": ("space", "bg"),
        "Header][Inactive": ("space", "bg"),
        "Selection": ("accent2", mix("accent2", "accent", 0.3)),
        "Tooltip": ("surface", "bg"),
        "View": ("bg", mix("bg", "surface", 0.5)),
        "Window": ("surface", "bg"),
    }
    out = []
    for g, (normal, alt) in groups.items():
        alt = alt if "," in alt else triple(alt)
        out.append(f"[Colors:{g}]")
        out.append(f"BackgroundAlternate={alt}")
        out.append(f"BackgroundNormal={triple(normal)}")
        for k, v in fgs.items():
            if g == "Selection" and k in ("ForegroundNormal", "ForegroundActive"):
                v = "255,255,255"
            if g == "Selection" and k == "ForegroundInactive":
                v = mix("sel_fg", "accent2", 0.25)
            out.append(f"{k}={v}")
        out.append("")
    return "\n".join(out)


KDE_EFFECTS = """[ColorEffects:Disabled]
Color=56,56,56
ColorAmount=0
ColorEffect=0
ContrastAmount=0.65
ContrastEffect=1
IntensityAmount=0.1
IntensityEffect=2

[ColorEffects:Inactive]
ChangeSelectionColor=true
Color=112,111,110
ColorAmount=0.025
ColorEffect=2
ContrastAmount=0.1
ContrastEffect=2
Enable=false
IntensityAmount=0
IntensityEffect=0
"""


def kde_wm():
    return "\n".join([
        "[WM]",
        f"activeBackground={triple('space')}",
        f"activeBlend={triple('accent')}",
        f"activeForeground={triple('ice')}",
        f"inactiveBackground={triple('bg')}",
        f"inactiveBlend={triple('fg_dim')}",
        f"inactiveForeground={triple('fg_dim')}",
        ""])


def kde_scheme():
    return "\n".join([
        KDE_EFFECTS, kde_groups(),
        "[General]", "ColorScheme=QxdSpace", "Name=Qxd Space", "Name[ru]=Qxd Космос",
        "shadeSortColumn=true", "",
        "[KDE]", "contrast=4", "",
        kde_wm()])


def kdeglobals():
    font = lambda family, size: f"{family},{size},-1,5,50,0,0,0,0,0"  # noqa: E731
    return "\n".join([
        "# Qxd Linux (package qxd-theme): what KDE programs look like for a user",
        "# who has not chosen yet, in Plasma and under the window managers. The",
        "# look-and-feel package org.qxd.space.desktop is applied at the first",
        "# login to Plasma; System Settings keeps your choices in ~/.config.",
        KDE_EFFECTS, kde_groups(),
        "[General]", "ColorScheme=QxdSpace",
        f"font={font('Inter', 10)}", f"menuFont={font('Inter', 10)}",
        f"toolBarFont={font('Inter', 9)}", f"smallestReadableFont={font('Inter', 8)}",
        f"fixed={font('JetBrains Mono', 10)}", "",
        "[Icons]", "Theme=breeze-dark", "",
        "[KDE]", "LookAndFeelPackage=org.qxd.space.desktop", "widgetStyle=Breeze", "contrast=4", "",
        kde_wm()])


# --- waybar ------------------------------------------------------------------

def waybar(wm):
    ws, win, lang = f"{wm}/workspaces", f"{wm}/window", f"{wm}/language"
    cfg = {
        "layer": "top",
        "position": "top",
        "height": 34,
        "margin-top": 6,
        "margin-left": 10,
        "margin-right": 10,
        "spacing": 4,
        "modules-left": ["image#qxd", ws, win],
        "modules-center": ["clock"],
        "modules-right": ["tray", lang, "pulseaudio", "network", "bluetooth", "cpu", "memory", "battery"],
        "image#qxd": {"path": "/usr/share/qxd/theme/qxd-mark-48.png", "size": 22, "tooltip": False,
                      "on-click": "fuzzel"},
        win: {"max-length": 48},
        lang: {"format": "{short}"},
        "clock": {"format": "{:%H:%M}", "format-alt": "{:%A, %d %B %Y}",
                  "tooltip-format": "<tt>{calendar}</tt>"},
        "pulseaudio": {"format": "{icon}  {volume}%", "format-muted": "",
                       "format-icons": {"default": ["", "", ""]},
                       "scroll-step": 5, "on-click": "pavucontrol"},
        "network": {"format-wifi": "  {essid}", "format-ethernet": "",
                    "format-disconnected": "", "tooltip-format": "{ifname}: {ipaddr}",
                    "on-click": "kitty -e nmtui"},
        "bluetooth": {"format": "", "format-disabled": "", "format-off": "",
                      "on-click": "kitty -e bluetoothctl"},
        "cpu": {"format": "  {usage}%", "interval": 5},
        "memory": {"format": "  {percentage}%", "interval": 10},
        "battery": {"format": "{icon}  {capacity}%", "format-charging": "  {capacity}%",
                    "format-icons": ["", "", "", "", ""],
                    "states": {"warning": 25, "critical": 10}},
        "tray": {"spacing": 8, "icon-size": 16},
    }
    head = (f"// Qxd Linux: the bar of {wm} (package qxd-theme). qxd-session starts waybar\n"
            "// with this while you have no ~/.config/waybar/config.\n")
    return head + json.dumps(cfg, indent=2, ensure_ascii=False) + "\n"


# --- fastfetch ---------------------------------------------------------------

def ansi_logo(cols=40):
    """The planet in "▀" and "▄" cells (two pixels a cell), 24-bit colour.
    Returns (text, width, height)."""
    m = mark_rgba(512, pad=0)
    box = m.getchannel("A").point(lambda a: 255 if a > 24 else 0).getbbox()
    m = m.crop(box)
    rows = round(cols * m.height / m.width)
    rows += rows % 2
    small = m.convert("RGBa").resize((cols, rows), Image.LANCZOS).convert("RGBA")
    px = small.load()
    bg = rgb("bg")

    def colour(x, y):
        r, g, b, a = px[x, y]
        if a < 40:
            return None
        f = min(1.0, a / 200)   # small sizes thin the glow out: lift it
        return tuple(round(c * f + k * (1 - f)) for c, k in zip((r, g, b), bg))

    lines = []
    for y in range(0, rows, 2):
        out, state = [], (None, None)
        for x in range(cols):
            top, bottom = colour(x, y), colour(x, y + 1)
            if top is None and bottom is None:
                want, ch = (None, None), " "
            elif bottom is None:
                want, ch = (top, None), "▀"
            elif top is None:
                want, ch = (bottom, None), "▄"
            else:
                want, ch = (top, bottom), "▀"
            if want != state:
                sgr = ["0"]
                if want[0]:
                    sgr.append("38;2;%d;%d;%d" % want[0])
                if want[1]:
                    sgr.append("48;2;%d;%d;%d" % want[1])
                out.append("\x1b[" + ";".join(sgr) + "m")
                state = want
            out.append(ch)
        out.append("\x1b[0m")
        lines.append("".join(out))
    return "\n".join(lines) + "\n", cols, rows // 2


# --- pictures ----------------------------------------------------------------

def wallpaper(w, h):
    """Deep space with the planet glowing in the right third."""
    cx, cy = round(w * 0.67), round(h * 0.46)
    img = space(w, h, glow_at=(cx, cy), glow_r=round(h * 0.62), seed=21)
    planet = mark_rgb(round(h * 0.42))
    screen(img, planet, (cx - planet.width // 2, cy - planet.height // 2))
    return img


def glass_preview(img):
    """A wallpaper with a floating panel of glass, for the Plasma settings."""
    w, h = img.size
    s = h / 1080
    over = Image.new("RGBA", img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(over)
    box = (round(w * 0.22), round(h - 74 * s), round(w * 0.78), round(h - 18 * s))
    d.rounded_rectangle(box, radius=round(14 * s), fill=rgb("surface") + (170,),
                        outline=rgb("accent") + (90,), width=max(1, round(s)))
    icon = mark_rgba(round(40 * s))
    over.alpha_composite(icon, (box[0] + round(16 * s), (box[1] + box[3] - icon.height) // 2))
    for i in range(5):
        x = box[0] + round((90 + i * 56) * s)
        d.rounded_rectangle((x, box[1] + round(14 * s), x + round(36 * s), box[3] - round(14 * s)),
                            radius=round(8 * s), fill=rgb("overlay") + (200,))
    out = img.convert("RGBA")
    out.alpha_composite(over)
    return out.convert("RGB")


def jpeg(img, path, quality=90):
    path.parent.mkdir(parents=True, exist_ok=True)
    img.save(path, "JPEG", quality=quality, optimize=True, progressive=True)


def png(img, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    img.save(path, optimize=True)


def main():
    check_palette()
    out = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else HERE / "files"
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)

    logo, lw, lh = ansi_logo()
    values = {"logo_width": lw, "logo_height": lh}
    src = HERE / "src"
    for f in sorted(src.rglob("*")):
        if f.is_dir():
            continue
        rel = f.relative_to(src)
        # Programs stay programs; the mode does not depend on the umask.
        mode = 0o755 if f.stat().st_mode & 0o111 else 0o644
        if f.name.endswith(".in"):
            write(out, rel.with_name(f.name[:-3]), render(f.read_text(), values, rel), mode)
        else:
            (out / rel).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(f, out / rel)
            (out / rel).chmod(mode)

    write(out, "usr/share/qxd/fastfetch/logo.ans", logo)
    write(out, "usr/share/qxd/theme/palette.json", json.dumps(PALETTE, indent=2) + "\n")
    write(out, "usr/share/konsole/QxdSpace.colorscheme", konsole_scheme())
    write(out, "usr/share/color-schemes/QxdSpace.colors", kde_scheme())
    write(out, "usr/share/qxd/etc-defaults/xdg/kdeglobals", kdeglobals())
    for wm in ("hyprland", "niri", "sway"):
        write(out, f"usr/share/qxd/session/waybar/{wm}.jsonc", waybar(wm))
    write(out, "usr/share/wallpapers/QxdSpace/metadata.json", json.dumps({
        "KPackageStructure": "Wallpaper/Images",
        "KPlugin": {"Authors": [{"Name": "Qxd Linux"}], "Id": "QxdSpace", "License": "MIT",
                    "Name": "Qxd Space", "Name[ru]": "Qxd Космос"}}, indent=4, ensure_ascii=False) + "\n")

    # Pictures: the wallpaper in two sizes; everything else points at it.
    walls = out / "usr/share/wallpapers/QxdSpace/contents/images"
    big = wallpaper(3840, 2160)
    jpeg(big, walls / "3840x2160.jpg")
    hd = wallpaper(1920, 1080)
    jpeg(hd, walls / "1920x1080.jpg")
    jpeg(hd.resize((640, 360), Image.LANCZOS), out / "usr/share/wallpapers/QxdSpace/contents/screenshot.jpg")
    wall4k = "usr/share/wallpapers/QxdSpace/contents/images/3840x2160.jpg"
    link(out, "usr/share/backgrounds/qxd/qxd-space.jpg", wall4k)
    for n in (48, 256):
        png(mark_rgba(n), out / f"usr/share/qxd/theme/qxd-mark-{n}.png")

    sddm = "usr/share/sddm/themes/qxd"
    link(out, f"{sddm}/background.jpg", wall4k)
    png(mark_rgba(256), out / sddm / "logo.png")
    jpeg(hd.resize((960, 540), Image.LANCZOS), out / sddm / "preview.jpg")

    lnf = "usr/share/plasma/look-and-feel/org.qxd.space.desktop/contents"
    link(out, f"{lnf}/splash/images/background.jpg", wall4k)
    png(mark_rgba(512), out / lnf / "splash/images/logo.png")
    full = glass_preview(hd)
    jpeg(full, out / lnf / "previews/fullscreenpreview.jpg")
    png(full.resize((480, 270), Image.LANCZOS), out / lnf / "previews/preview.png")
    print(out)


if __name__ == "__main__":
    main()
