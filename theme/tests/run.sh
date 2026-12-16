#!/bin/sh
# theme/tests/run.sh: qxd-theme is what gen_theme.py makes, and every file
# of it is read the way its program reads it. Where the program itself is on
# the build machine, the program does the reading (kitty, sway, i3, i3status,
# rofi, dunst, picom, fuzzel, glib-compile-schemas, fontconfig); otherwise a
# parser of the format (JSON, INI, XML, KDL by its grammar's rules).
# Programs that are missing are reported as skipped, not passed.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
TOP=$(cd "$HERE/.." && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/qxd-theme-test.XXXXXX")
trap 'rm -rf "$T"' EXIT
F=$TOP/files/usr
E=$F/share/qxd/etc-defaults
SS=$F/share/qxd/session
pass=0 fail=0 skip=0
ok() { pass=$((pass + 1)); printf '  ok    %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '  FAIL  %s\n' "$1"; [ ! -s "$T/out" ] || sed 's/^/        /' "$T/out" | head -n 15; }
skipped() { skip=$((skip + 1)); printf '  skip  %s (%s)\n' "$1" "$2"; }
check() { _d=$1; shift; if "$@" >"$T/out" 2>&1; then ok "$_d"; else bad "$_d"; fi; }
have() { command -v "$1" >/dev/null 2>&1; }
section() { printf '\n== %s\n' "$*"; }
py() { python3 -I "$@"; }

section "generated files"
check "gen_theme.py runs (palette contrast checked inside)" python3 "$TOP/gen_theme.py" "$T/gen"
# Text is compared byte for byte; pictures by size (an encoder of another
# version may write other bytes for the same picture).
check "theme/files is up to date (run theme/gen_theme.py)" py - "$T/gen" "$TOP/files" <<'PYEOF'
import os, sys
from PIL import Image
a, b = sys.argv[1], sys.argv[2]
def tree(root):
    out = {}
    for d, dirs, files in os.walk(root):
        for n in files:
            p = os.path.join(d, n)
            out[os.path.relpath(p, root)] = p
    return out
ta, tb = tree(a), tree(b)
bad = sorted(set(ta) ^ set(tb))
for rel in sorted(set(ta) & set(tb)):
    pa, pb = ta[rel], tb[rel]
    if os.path.islink(pa) or os.path.islink(pb):
        if not (os.path.islink(pa) and os.path.islink(pb) and os.readlink(pa) == os.readlink(pb)):
            bad.append(rel)
    elif rel.endswith((".png", ".jpg")):
        if Image.open(pa).size != Image.open(pb).size:
            bad.append(rel)
    elif open(pa, "rb").read() != open(pb, "rb").read() or os.stat(pa).st_mode != os.stat(pb).st_mode:
        bad.append(rel)
if bad:
    sys.exit("differs: " + " ".join(bad[:20]))
PYEOF
check "no placeholder left in any text file" sh -c "! grep -rIl '{{' '$F' | grep -v '\.qml$'"
check "symbolic links point inside the package" py - "$TOP/files" <<'PYEOF'
import os, sys
root = os.path.realpath(sys.argv[1])
for d, dirs, files in os.walk(sys.argv[1]):
    for n in files + dirs:
        p = os.path.join(d, n)
        if os.path.islink(p):
            t = os.path.realpath(p)
            if not t.startswith(root + "/") or not os.path.exists(t):
                sys.exit(f"{p} -> {os.readlink(p)}")
PYEOF
check "only usr/ (etc files go to etc-defaults)" test "$(ls "$TOP/files")" = usr

section "pictures"
check "wallpapers 3840x2160 and 1920x1080, a preview for Plasma" py - "$F/share/wallpapers/QxdSpace/contents" <<'PYEOF'
import sys
from PIL import Image
d = sys.argv[1]
for name, size in (("images/3840x2160.jpg", (3840, 2160)), ("images/1920x1080.jpg", (1920, 1080)),
                   ("screenshot.jpg", (640, 360))):
    got = Image.open(f"{d}/{name}").size
    assert got == size, (name, got)
PYEOF
check "/usr/share/backgrounds/qxd/qxd-space.jpg is the 4K wallpaper" test "$(readlink -f "$F/share/backgrounds/qxd/qxd-space.jpg")" = "$(readlink -f "$F/share/wallpapers/QxdSpace/contents/images/3840x2160.jpg")"
check "the planet with transparency: 48, 256 and 512 pixels" py - "$F/share" <<'PYEOF'
import sys
from PIL import Image
d = sys.argv[1]
for p, n in ((f"{d}/qxd/theme/qxd-mark-48.png", 48), (f"{d}/qxd/theme/qxd-mark-256.png", 256),
             (f"{d}/sddm/themes/qxd/logo.png", 256),
             (f"{d}/plasma/look-and-feel/org.qxd.space.desktop/contents/splash/images/logo.png", 512)):
    im = Image.open(p)
    assert im.size == (n, n) and im.mode == "RGBA", (p, im.size, im.mode)
    a = im.getchannel("A")
    assert a.getpixel((0, 0)) == 0 and a.getextrema()[1] == 255, p
PYEOF

section "palette"
check "palette.json: the 16 terminal colours and the named ones" py - "$F/share/qxd/theme/palette.json" <<'PYEOF'
import json, re, sys
p = json.load(open(sys.argv[1]))
for k in ["bg", "surface", "overlay", "line", "fg", "fg_dim", "accent", "accent2", "sel_bg", "sel_fg", "ice", "space"] + [f"c{i}" for i in range(16)]:
    assert re.fullmatch(r"#[0-9a-f]{6}", p[k]), k
PYEOF
check "kitty, Konsole and the palette agree on all 16 colours" py - "$F/share" "$E/xdg/kitty/kitty.conf" <<'PYEOF'
import configparser, json, re, sys
d, kitty = sys.argv[1], sys.argv[2]
p = json.load(open(f"{d}/qxd/theme/palette.json"))
k = dict(re.findall(r"^(color\d+)\s+(#[0-9a-f]{6})$", open(kitty).read(), re.M))
c = configparser.ConfigParser(interpolation=None, strict=False); c.optionxform = str
c.read(f"{d}/konsole/QxdSpace.colorscheme")
for i in range(16):
    want = p[f"c{i}"]
    assert k[f"color{i}"] == want, (i, k[f"color{i}"], want)
    sect = f"Color{i}" if i < 8 else f"Color{i - 8}Intense"
    rgb = "#%02x%02x%02x" % tuple(int(x) for x in c[sect]["Color"].split(","))
    assert rgb == want, (sect, rgb, want)
PYEOF

section "terminals"
if have kitty; then
    # kitty's own parser. cursor_trail is from kitty 0.37: an older kitty
    # here says it does not know it, and nothing else may be said.
    check "kitty reads kitty.conf (kitty $(kitty --version | cut -d' ' -f2))" sh -c "
        kitty +runpy 'from kitty.config import load_config; load_config(\"$E/xdg/kitty/kitty.conf\")' 2>&1 |
            grep -v 'Ignoring unknown config key: cursor_trail\$' | grep . && exit 1; exit 0"
else
    skipped "kitty reads kitty.conf" "no kitty here"
fi
check "Konsole: profile and colour scheme are INI, the profile uses the scheme" py - "$F/share/konsole" "$E/xdg/konsolerc" <<'PYEOF'
import configparser, sys
d, rc = sys.argv[1], sys.argv[2]
def ini(p):
    c = configparser.ConfigParser(interpolation=None, strict=True); c.optionxform = str
    c.read_string(open(p).read()); return c
prof = ini(f"{d}/Qxd.profile")
assert prof["Appearance"]["ColorScheme"] == "QxdSpace"
cs = ini(f"{d}/QxdSpace.colorscheme")
assert cs["General"]["Opacity"] == "0.88" and cs["General"]["Blur"] == "true"
assert ini(rc)["Desktop Entry"]["DefaultProfile"] == "Qxd.profile"
PYEOF
check "fastfetch: config.jsonc is JSON with comments, logo of 40x15 cells" py - "$E/xdg/fastfetch/config.jsonc" "$F/share/qxd/fastfetch/logo.ans" <<'PYEOF'
import json, re, sys
src = open(sys.argv[1]).read()
src = re.sub(r'^\s*//.*$', '', src, flags=re.M)
c = json.loads(src)
assert c["logo"]["source"] == "/usr/share/qxd/fastfetch/logo.ans"
lines = open(sys.argv[2]).read().split("\n")[:-1]
assert len(lines) == c["logo"]["height"] == 15, len(lines)
for ln in lines:
    vis = re.sub(r"\x1b\[[0-9;]*m", "", ln)
    assert len(vis) == c["logo"]["width"] == 40, (len(vis), vis)
    assert ln.endswith("\x1b[0m")
mods = [m["type"] if isinstance(m, dict) else m for m in c["modules"]]
assert "command" in mods and "colors" in mods
PYEOF
R=$F/lib/qxd/fastfetch-rover
mkdir -p "$T/ff/gens/1" "$T/ff/gens/2" "$T/ff/run" "$T/ff/snaps/pre-update-x"
printf 'a\nb\n' >"$T/ff/gens/1/packages"; printf 'a\nb\nc\n' >"$T/ff/gens/2/packages"
: >"$T/ff/snaps/pre-update-x.info"
# Run as fastfetch runs it: by its path (so it must be a program).
ffr() { QXD_GENS=$T/ff/gens QXD_RUN=$T/ff/run QXD_SNAPSHOTS=$T/ff/snaps "$R" "$@"; }
check "fastfetch-rover is a program (mode 755)" test "$(stat -c %a "$R")" = 755
check "fastfetch-rover: nothing where Qxd is not installed" test -z "$(ffr generation)$(ffr rollback)"
ln -s 2 "$T/ff/gens/current"; ln -s ../../qxd/gens/2 "$T/ff/run/booted"
check "fastfetch-rover generation: 2 · 3 packages" test "$(ffr generation)" = "2 · 3 packages"
check "fastfetch-rover rollback: the older generation and the restore point" test "$(ffr rollback)" = "1 older generation, 1 restore point in the boot menu"
rm "$T/ff/run/booted"; ln -s ../../qxd/gens/1 "$T/ff/run/booted"
check "fastfetch-rover generation: booted 1, next boot 2" test "$(ffr generation)" = "1 · 2 packages (next boot: 2)"

section "window managers (the login-time keyboard filled in as qxd-session does)"
kb() { sed -e 's/@XKB_LAYOUT@/us,ru/g' -e 's/@XKB_OPTIONS@/grp:alt_shift_toggle/g' "$1" >"$2"; }
kb "$SS/sway/config" "$T/sway.conf"
kb "$SS/i3/config" "$T/i3.conf"
# The headless back-end of wlroots: no GPU, no seat needed to read a config.
swayc() { env XDG_RUNTIME_DIR="$T" WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 sway -C -c "$1"; }
if have sway; then
    check "sway -C reads the Qxd sway config" swayc "$T/sway.conf"
    { cat "$T/sway.conf"; echo "bogus_command 1"; } >"$T/sway-bad.conf"
    check "... and refuses a broken copy of it (the check checks)" sh -c "! env XDG_RUNTIME_DIR='$T' WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 sway -C -c '$T/sway-bad.conf'"
else skipped "sway -C" "no sway here"; fi
if have i3; then
    check "i3 -C reads the Qxd i3 config" i3 -C -c "$T/i3.conf"
    { cat "$T/i3.conf"; echo "bogus_command 1"; } >"$T/i3-bad.conf"
    check "... and refuses a broken copy of it (the check checks)" sh -c "! i3 -C -c '$T/i3-bad.conf'"
else skipped "i3 -C" "no i3 here"; fi
if have i3status; then
    check "i3status reads its config (one line of output)" sh -c "timeout 5 i3status -c '$E/xdg/i3status/config' | head -n 3 | grep -q full_text"
else skipped "i3status" "no i3status here"; fi
# Hyprland and niri are not on the build machine: their configurations are
# read by the programs themselves in the desktop ISO test. Here, the rules of
# their formats.
check "Hyprland: braces balance, every bind names a dispatcher, colours are rgba()" py - "$SS/hyprland/hyprland.conf" "$SS/hyprland/hyprlock.conf" "$SS/hyprland/hypridle.conf" <<'PYEOF'
import re, sys
for path in sys.argv[1:]:
    depth = 0
    for n, line in enumerate(open(path), 1):
        s = line.split("#", 1)[0].strip() if not re.search(r"rgba?\(|#[0-9a-fA-F]{6}", line) else line.strip()
        if s.startswith("#"):
            continue
        depth += s.count("{") - s.count("}")
        assert depth >= 0, (path, n)
        if path.endswith("hyprland.conf") and re.match(r"bind[elmr]*\s*=", s):
            parts = [p.strip() for p in s.split("=", 1)[1].split(",")]
            assert len(parts) >= 3 and parts[2], (n, s)
        for col in re.findall(r"rgba\(([^)]*)\)", s):
            assert re.fullmatch(r"[0-9a-f]{8}|\d+, ?\d+, ?\d+, ?[0-9.]+", col), (n, col)
    assert depth == 0, path
PYEOF
check "niri: config.kdl is KDL (nodes, strings, braces)" py - "$SS/niri/config.kdl" <<'PYEOF'
import re, sys
src = open(sys.argv[1]).read()
src = re.sub(r"/\*.*?\*/", "", src, flags=re.S)
depth = 0
for n, line in enumerate(src.split("\n"), 1):
    s = re.sub(r'"(?:\\.|[^"\\])*"', '""', line)   # strings
    s = s.split("//", 1)[0].strip()
    assert s.count('"') % 2 == 0, (n, line)
    depth += s.count("{") - s.count("}")
    assert depth >= 0, (n, line)
    if s and not s.startswith(("}", "/-")):
        assert re.match(r'^[A-Za-z0-9_+\-]|^""', s), (n, line)
assert depth == 0
PYEOF

section "bars, launchers, notifications, lock"
check "waybar: three bars are JSON with comments; style.css balances" py - "$SS/waybar" <<'PYEOF'
import json, re, sys
d = sys.argv[1]
for wm in ("hyprland", "niri", "sway"):
    c = json.loads(re.sub(r"^\s*//.*$", "", open(f"{d}/{wm}.jsonc").read(), flags=re.M))
    for side in ("modules-left", "modules-center", "modules-right"):
        for m in c[side]:
            assert m.split("/")[0] in ("image#qxd", wm, "clock", "tray", "pulseaudio", "network", "bluetooth", "cpu", "memory", "battery"), m
    assert f"{wm}/workspaces" in c["modules-left"]
css = open(f"{d}/style.css").read()
assert css.count("{") == css.count("}")
PYEOF
if have fuzzel && fuzzel --help 2>&1 | grep -q -- --check-config; then
    check "fuzzel --check-config" fuzzel --check-config --config "$E/xdg/fuzzel/fuzzel.ini"
elif have fuzzel; then
    skipped "fuzzel --check-config" "fuzzel $(fuzzel --version | cut -d' ' -f3) has no --check-config (1.10 has)"
else skipped "fuzzel --check-config" "no fuzzel here"; fi
if have swaylock; then
    check "swaylock: every key is one of its options" sh -c "
        for k in \$(sed -n 's/^\([a-z-]*\).*/\1/p' '$E/swaylock/config'); do
            swaylock --help 2>&1 | grep -q -- \"--\$k\" || { echo \"unknown: \$k\"; exit 1; }
        done"
else skipped "swaylock options" "no swaylock here"; fi
check "mako: every line is a known option or a [criteria] section" py - "$SS/mako/config" <<'PYEOF'
import sys
known = {"font", "background-color", "text-color", "width", "height", "outer-margin", "margin", "padding",
         "border-size", "border-color", "border-radius", "progress-color", "icons", "max-icon-size",
         "icon-path", "markup", "actions", "history", "format", "default-timeout", "ignore-timeout",
         "group-by", "max-visible", "sort", "output", "layer", "anchor", "max-history", "text-alignment",
         "icon-location", "invisible", "on-button-left", "on-button-right", "on-button-middle", "on-touch"}
for n, line in enumerate(open(sys.argv[1]), 1):
    s = line.strip()
    if not s or s.startswith("#") or (s.startswith("[") and s.endswith("]")):
        continue
    k = s.split("=", 1)[0]
    assert k in known, (n, k)
PYEOF
if have xvfb-run && have rofi; then
    check "rofi reads the Qxd theme" sh -c "XDG_CONFIG_HOME='$T/none' xvfb-run -a rofi -theme '$SS/rofi/qxd.rasi' -dump-theme >'$T/rofi.out' 2>&1 && grep -q 'window' '$T/rofi.out' && ! grep -qi 'error\|failed' '$T/rofi.out'"
else skipped "rofi -dump-theme" "no rofi or xvfb-run here"; fi
if have xvfb-run && have picom; then
    # Xvfb has no vsync and no DRI3 (errors of the drivers, not of the file).
    check "picom reads picom.conf" sh -c "xvfb-run -a picom --config '$E/xdg/picom.conf' --diagnostics >'$T/picom.out' 2>&1; grep -q 'Config file used: $E/xdg/picom.conf' '$T/picom.out' && ! grep -i 'parse_config\|configuration file' '$T/picom.out'"
else skipped "picom --diagnostics" "no picom or xvfb-run here"; fi
if have xvfb-run && have dunst; then
    # The time limit inside the X session: xvfb-run then stops its server too.
    check "dunst reads dunstrc (no warning about it)" sh -c "XDG_CONFIG_HOME='$T/none' xvfb-run -a timeout 3 dunst -config '$E/xdg/dunst/dunstrc' -verbosity info >'$T/dunst.out' 2>&1; grep -qi 'dunstrc' '$T/dunst.out' && ! grep -i 'warn\|invalid\|unknown' '$T/dunst.out'"
else skipped "dunst" "no dunst or xvfb-run here"; fi

# Every icon a bar shows is in a font the bar names (bar_icons.py): waybar's
# CSS with its configurations, i3bar's font with i3status.
section "icons of the bars"
if have fc-match && have fc-query && [ -n "$(fc-list 'Font Awesome 7 Free Solid' family)" ] &&
    [ -n "$(fc-list 'Font Awesome 7 Brands' family)" ]; then
    check "waybar: every icon of its settings is in a font its CSS names" \
        py "$HERE/bar_icons.py" css "$SS/waybar/style.css" "$SS"/waybar/*.jsonc
    check "i3bar: every icon of i3status is in a font of the bar" \
        py "$HERE/bar_icons.py" i3 "$SS/i3/config" "$E/xdg/i3status/config"
else
    skipped "icons of the bars" "Font Awesome 7 (package font-awesome) is not installed here"
fi

section "GTK, fonts, cursors, GNOME"
check "GTK 3 and 4 settings: INI, dark, Inter" py - "$E/xdg/gtk-3.0/settings.ini" "$E/xdg/gtk-4.0/settings.ini" <<'PYEOF'
import configparser, sys
for p in sys.argv[1:]:
    c = configparser.ConfigParser(interpolation=None, strict=True); c.read(p)
    s = c["Settings"]
    assert s["gtk-application-prefer-dark-theme"] in ("true", "1") and s["gtk-font-name"].startswith("Inter"), p
PYEOF
check "fontconfig: 56-qxd-fonts.conf is well-formed XML of fontconfig" sh -c "xmllint --noout '$E/fonts/conf.d/56-qxd-fonts.conf' && grep -q '<fontconfig>' '$E/fonts/conf.d/56-qxd-fonts.conf'"
if have fc-match && [ -d /etc/fonts/conf.d ]; then
    # The build machine's conf.d with ours added, in the order of the names.
    mkdir -p "$T/fc/conf.d"
    for f in /etc/fonts/conf.d/*.conf; do ln -s "$f" "$T/fc/conf.d/"; done
    cp "$E/fonts/conf.d/56-qxd-fonts.conf" "$T/fc/conf.d/"
    sed "s|<include ignore_missing=\"yes\">conf.d</include>|<include>$T/fc/conf.d</include>|" /etc/fonts/fonts.conf >"$T/fc/fonts.conf"
    if fc-list | grep -q 'JetBrains Mono'; then
        check "fontconfig: monospace is JetBrains Mono" sh -c "FONTCONFIG_FILE='$T/fc/fonts.conf' fc-match -f '%{family}' monospace | grep -q 'JetBrains Mono'"
    else skipped "fontconfig: monospace" "no JetBrains Mono here"; fi
    if fc-list | grep -q ': Inter[,:]'; then
        check "fontconfig: sans-serif is Inter" sh -c "FONTCONFIG_FILE='$T/fc/fonts.conf' fc-match -f '%{family}' sans-serif | grep -q '^Inter'"
    else skipped "fontconfig: sans-serif" "no Inter here"; fi
else skipped "fc-match" "no fontconfig here"; fi
GI=/usr/share/glib-2.0/schemas/org.gnome.desktop.interface.gschema.xml
if have glib-compile-schemas && [ -f "$GI" ]; then
    # accent-color is from GNOME 47; the schemas here may be older.
    mkdir -p "$T/schemas" && cp /usr/share/glib-2.0/schemas/*.xml "$T/schemas/"
    if grep -q '"accent-color"' "$GI"; then
        cp "$F/share/glib-2.0/schemas/90_qxd-theme.gschema.override" "$T/schemas/"
        _note=""
    else
        grep -v '^accent-color=' "$F/share/glib-2.0/schemas/90_qxd-theme.gschema.override" >"$T/schemas/90_qxd-theme.gschema.override"
        _note=" (accent-color left out: GNOME schemas older than 47 here)"
    fi
    check "glib-compile-schemas --strict takes the override$_note" glib-compile-schemas --strict --dry-run "$T/schemas"
else skipped "glib-compile-schemas" "no GNOME schemas here"; fi
check "cursor theme index: inherits Adwaita" grep -qx 'Inherits=Adwaita' "$F/share/icons/default/index.theme"

section "KDE Plasma"
check "QxdSpace.colors and kdeglobals: INI with every colour group" py - "$F/share/color-schemes/QxdSpace.colors" "$E/xdg/kdeglobals" <<'PYEOF'
import configparser, sys
for p in sys.argv[1:]:
    c = configparser.ConfigParser(interpolation=None, strict=True); c.optionxform = str
    c.read_string("\n".join(l for l in open(p).read().split("\n") if not l.startswith("#")))
    for g in ("Button", "Complementary", "Header", "Selection", "Tooltip", "View", "Window"):
        sec = c[f"Colors:{g}"]
        for k in ("BackgroundNormal", "BackgroundAlternate", "ForegroundNormal", "DecorationFocus"):
            v = [int(x) for x in sec[k].split(",")]
            assert len(v) == 3 and all(0 <= x <= 255 for x in v), (p, g, k)
    assert "WM" in c
kg = configparser.ConfigParser(interpolation=None, strict=True); kg.optionxform = str
kg.read_string("\n".join(l for l in open(sys.argv[2]).read().split("\n") if not l.startswith("#")))
assert kg["KDE"]["LookAndFeelPackage"] == "org.qxd.space.desktop"
assert len(kg["General"]["font"].split(",")) == 10 and kg["General"]["fixed"].startswith("JetBrains Mono,")
PYEOF
check "look-and-feel package: metadata.json, defaults, splash and previews" py - "$F/share/plasma/look-and-feel/org.qxd.space.desktop" <<'PYEOF'
import configparser, json, os, sys
d = sys.argv[1]
m = json.load(open(f"{d}/metadata.json"))
assert m["KPlugin"]["Id"] == os.path.basename(d) and m["KPackageStructure"] == "Plasma/LookAndFeel"
c = configparser.ConfigParser(interpolation=None, strict=True); c.optionxform = str
c.read(f"{d}/contents/defaults")
assert c["kdeglobals][General"]["ColorScheme"] == "QxdSpace"
for f in ("splash/Splash.qml", "splash/images/logo.png", "splash/images/background.jpg",
          "previews/preview.png", "previews/fullscreenpreview.jpg"):
    assert os.path.exists(f"{d}/contents/{f}"), f
PYEOF
check "wallpaper package: metadata.json of Wallpaper/Images" py - "$F/share/wallpapers/QxdSpace/metadata.json" <<'PYEOF'
import json, sys
m = json.load(open(sys.argv[1]))
assert m["KPackageStructure"] == "Wallpaper/Images" and m["KPlugin"]["Id"] == "QxdSpace"
PYEOF

section "SDDM theme"
check "metadata.desktop and theme.conf are INI; Qt 6, Main.qml, the background" py - "$F/share/sddm/themes/qxd" <<'PYEOF'
import configparser, os, sys
d = sys.argv[1]
c = configparser.ConfigParser(interpolation=None, strict=True); c.optionxform = str
c.read(f"{d}/metadata.desktop")
s = c["SddmGreeterTheme"]
assert s["QtVersion"] == "6" and s["MainScript"] == "Main.qml" and s["ConfigFile"] == "theme.conf"
t = configparser.ConfigParser(interpolation=None, strict=True); t.optionxform = str
t.read(f"{d}/theme.conf")
assert os.path.exists(os.path.join(d, t["General"]["background"]))
for f in ("Main.qml", "Glass.qml", "Avatar.qml", "logo.png", "preview.jpg"):
    assert os.path.exists(f"{d}/{f}"), f
PYEOF

# The theme in a greeter of its own (sddm_greeter.py): Qt Quick draws it,
# keys and clicks drive it. QXD_QT_PYTHON: a Python with PySide6, if the
# system one has none. QXD_SDDM_SHOTS: where to keep the pictures.
section "SDDM theme, drawn by Qt Quick and used like a person would"
QTPY=${QXD_QT_PYTHON:-python3}
if have xvfb-run && "$QTPY" -I -c 'import PySide6.QtQuick' 2>/dev/null; then
    mkdir -p "$T/sess" "${QXD_SDDM_SHOTS:=$T/shots}"
    sh "$TOP/../profiles/mksessions.sh" "$TOP/../profiles" "$T/sess" >/dev/null
    xvfb-run -a -s '-screen 0 1920x1080x24' timeout 300 "$QTPY" -I "$HERE/sddm_greeter.py" \
        "$F/share/sddm/themes/qxd" "$T/sess/usr/share" "$QXD_SDDM_SHOTS" >"$T/greeter.out" 2>&1
    grep -E '^  (ok|FAIL) ' "$T/greeter.out"
    pass=$((pass + $(grep -c '^  ok ' "$T/greeter.out")))
    fail=$((fail + $(grep -c '^  FAIL ' "$T/greeter.out")))
    if ! grep -q '^sddm theme: [0-9]* passed, 0 failed' "$T/greeter.out"; then
        fail=$((fail + 1)); echo "  FAIL  the greeter did not finish:"; tail -n 15 "$T/greeter.out" | sed 's/^/        /'
    fi
else
    skipped "SDDM theme in Qt Quick" "no PySide6 (QXD_QT_PYTHON) or no xvfb-run here"
fi

printf '\ntheme: %d passed, %d failed, %d skipped\n' "$pass" "$fail" "$skip"
[ "$fail" -eq 0 ]
