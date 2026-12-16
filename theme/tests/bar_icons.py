"""Every icon a bar shows is in a font the bar names, as fontconfig finds
them on this machine.

    python3 bar_icons.py css STYLE.CSS SHOWN...   waybar: font-family of the CSS
    python3 bar_icons.py i3 CONFIG SHOWN...       i3bar: "font pango:..." of i3

SHOWN are the files whose text the bar shows (waybar's configurations,
i3status's). An icon is a character of the Private Use Area (U+E000..F8FF);
a named family counts only if fontconfig has that very family (not another
font in its place). Exits non-zero, naming the icons no named font has.
"""
import re
import subprocess
import sys

GENERIC = ("sans-serif", "serif", "monospace")


def families(kind, path):
    text = open(path, encoding="utf-8").read()
    if kind == "css":
        m = re.search(r"font-family:\s*([^;]+);", text)
        return [f.strip().strip("\"'") for f in m.group(1).split(",")]
    # i3bar uses the font of its "bar { }" block, else the global one.
    bar = re.search(r"^bar\s*\{(.*?)^\}", text, re.M | re.S)
    m = (bar and re.search(r"^\s*font pango:(.+)$", bar.group(1), re.M)) or \
        re.search(r"^font pango:(.+)$", text, re.M)
    names = [f.strip() for f in m.group(1).split(",")]
    names[-1] = re.sub(r"\s+\d+(\.\d+)?$", "", names[-1])  # the size
    return names


def charset(family):
    """The characters of `family`, or None when fontconfig does not have it."""
    out = subprocess.run(["fc-match", "-f", "%{family}\t%{file}", family],
                         capture_output=True, text=True, check=True).stdout
    names, _, path = out.partition("\t")
    if family not in names.split(","):
        return None
    ranges = subprocess.run(["fc-query", "-f", "%{charset}", path],
                            capture_output=True, text=True, check=True).stdout
    chars = set()
    for part in ranges.split():
        a, _, b = part.partition("-")
        chars.update(range(int(a, 16), int(b or a, 16) + 1))
    return chars


def main():
    kind, conf, shown = sys.argv[1], sys.argv[2], sys.argv[3:]
    named = [f for f in families(kind, conf) if f not in GENERIC]
    sets = {f: charset(f) for f in named}
    icons = set()
    for path in shown:
        icons.update(ord(c) for c in open(path, encoding="utf-8").read() if 0xE000 <= ord(c) <= 0xF8FF)
    print("fonts:", ", ".join(f if sets[f] is not None else f + " (not installed)" for f in named))
    print(len(icons), "icons in", len(shown), "files")
    missing = [f"U+{c:04X}" for c in sorted(icons) if not any(s and c in s for s in sets.values())]
    if not icons:
        sys.exit("no icons found: wrong files?")
    if missing:
        sys.exit("in none of the named fonts: " + " ".join(missing))


if __name__ == "__main__":
    main()
