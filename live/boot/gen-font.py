#!/usr/bin/env python3
"""Russian in the boot menu: an 8x16 font for Limine with Cyrillic letters.

Limine's menu font is code page 437 (no Cyrillic), and its terminal decodes
UTF-8 and maps every character to a CP437 glyph number. So the boot menu gets:

  * this font (term_font), Terminus Bold 8x16 laid out as code page 866:
    the Cyrillic letters sit where CP437 has its accented and Greek letters,
    box drawing stays where it was;
  * menu text converted by live/mklive.sh: UTF-8 -> CP866 bytes -> the CP437
    characters with those numbers (iconv), which Limine draws with the
    glyphs of this font, i.e. as the Cyrillic letters.

    python3 live/boot/gen-font.py TERMINUS_TARBALL_OR_BDF [OUT]

TERMINUS: the source of the Terminus font 4.49 (bootstrap/sources), SIL Open
Font License 1.1 (live/boot/OFL-Terminus.txt). OUT defaults to
live/boot/qxd-866-8x16.fnt: 256 glyphs x 16 bytes, rows top to bottom.
"""
import pathlib
import sys
import tarfile

HERE = pathlib.Path(__file__).resolve().parent

# CP437 graphics for the control range, as on a VGA screen.
LOW = "\u0000☺☻♥♦♣♠•◘○◙♂♀♪♫☼►◄↕‼¶§▬↨↑↓→←∟↔▲▼"


def slot_char(n):
    if n < 0x20:
        return LOW[n]
    if n == 0x7F:
        return "⌂"
    return bytes([n]).decode("cp866")


def read_bdf(text):
    glyphs, ascent = {}, 12
    it = iter(text.splitlines())
    for line in it:
        if line.startswith("FONT_ASCENT"):
            ascent = int(line.split()[1])
        if not line.startswith("STARTCHAR"):
            continue
        enc, bbx, rows = None, None, []
        for line in it:
            if line.startswith("ENCODING"):
                enc = int(line.split()[1])
            elif line.startswith("BBX"):
                bbx = tuple(int(v) for v in line.split()[1:])
            elif line == "BITMAP":
                for line in it:
                    if line == "ENDCHAR":
                        break
                    rows.append(int(line, 16))
                break
        w, h, xoff, yoff = bbx
        cell = [0] * 16
        top = ascent - (h + yoff)
        nbytes = (w + 7) // 8
        for i, r in enumerate(rows):
            y = top + i
            if 0 <= y < 16:
                bits = r >> (8 * nbytes - 8) if nbytes > 1 else r
                cell[y] = (bits >> xoff) & 0xFF if xoff >= 0 else (bits << -xoff) & 0xFF
        glyphs[enc] = bytes(cell)
    return glyphs


def main():
    src = pathlib.Path(sys.argv[1])
    out = pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 else HERE / "qxd-866-8x16.fnt"
    if src.suffix == ".bdf":
        text = src.read_text(encoding="latin-1")
    else:
        with tarfile.open(src) as t:
            member = next(m for m in t.getmembers() if m.name.endswith("/ter-u16b.bdf"))
            text = t.extractfile(member).read().decode("latin-1")
    glyphs = read_bdf(text)
    font, missing = bytearray(), []
    for n in range(256):
        ch = slot_char(n)
        g = glyphs.get(ord(ch))
        if g is None:
            missing.append(f"{n:#04x} {ch!r}")
            g = bytes(16)
        font += g
    out.write_bytes(bytes(font))
    print(f"{out}: {len(font)} bytes; no glyph for: {', '.join(missing) or 'none'}")


if __name__ == "__main__":
    main()
