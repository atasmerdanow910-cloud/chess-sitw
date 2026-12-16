"""Screenshots of qxd-install with the real dialog(1).

    python3 screens.py OUTDIR SCENARIO QXD-INSTALL [ARGS...]     (needs pyte)

A scenario is typed like a person in a pseudo-terminal (the installer tests use it so);
at its named steps the emulated screen is saved as OUTDIR/NAME.html, with the
colours dialog drew. screens.js turns them into PNG files; screens.sh runs it
all against a fake machine. The TUI scenarios start in English and switch to
Russian on the start screen (its "L" item), so the build host needs no Russian
locale. Exit status: that of qxd-install, or 2 if a screen did not appear.
"""
import fcntl, html, os, pty, re, select, struct, sys, termios, time

import pyte

ENTER, TAB, DOWN = "\r", "\t", "\x1bOB"  # keypad mode: curses enables it in dialog

# (text that must be on the screen, keys to type then, name of a shot taken
# before typing or None). Menu items are reached by their hotkey (the first
# letter of the tag): dialog moves to the next item that starts with it.
SCENARIOS = {
    "desktop-ru": [
        ("how do you want to install", "L" + ENTER, None),
        ("как установить систему", "1", None),
        ("как установить систему", ENTER, "01-start"),
        ("Установить Qxd Linux на", ENTER, "02-desktop-disk"),
        ("Ваше имя", "Алексей Тестов", None),
        ("Алексей Тестов", ENTER, "03-desktop-name"),
        ("Логин", ENTER, "04-desktop-login"),  # proposed: aleksey
        ("Пароль:", "mars" + ENTER, None),
        ("Ещё раз", "mars" + ENTER, None),
        ("ВСЕ ДАННЫЕ", "", "05-desktop-ready"),
        ("ВСЕ ДАННЫЕ", DOWN + DOWN, None),  # "Другой рабочий стол" (no tags here)
        ("ВСЕ ДАННЫЕ", ENTER, None),
        ("ОЗУ:", ENTER, "06-desktop-choose"),  # keeps the highlighted one
        ("ВСЕ ДАННЫЕ", ENTER, None),  # "install" is the default item
        ("пробный прогон завершён", "", "07-desktop-done"),
    ],
    "base-ru": [
        ("how do you want to install", "L" + ENTER, None),
        ("как установить систему", "2", None),
        ("как установить систему", ENTER, None),
        ("собери сам", "", "10-base-menu"),
        ("собери сам", "D" + ENTER, None),  # Disk
        ("Установить Qxd Linux на", ENTER, None),
        ("Стереть весь диск", ENTER, None),  # auto
        ("собери сам", "U" + ENTER, None),  # UserAccount
        ("Ваше имя", "Ада Лавлейс" + ENTER, None),
        ("Логин", ENTER, None),  # proposed: ada
        ("Пароль:", "mars" + ENTER, None),
        ("Ещё раз", "mars" + ENTER, None),
        ("собери сам", "P" + ENTER, None),  # Packages
        ("Дополнительные пакеты", "git htop", None),
        ("git htop", ENTER, None),
        ("собери сам", "I", None),  # Install
        ("собери сам", "", "11-base-menu-filled"),
        ("собери сам", ENTER, None),
        ("Отредактировать system.toml", ENTER, None),  # No (the default)
        ("БУДУТ СТЁРТЫ", TAB, None),  # to Yes
        ("БУДУТ СТЁРТЫ", ENTER, "12-base-confirm"),
        ("Базовая система установлена", "", "13-base-installed"),
        ("Базовая система установлена", ENTER, None),  # Chroot (dry run: printed)
        ("Базовая система установлена", "F", None),  # Finish
        ("Базовая система установлена", ENTER, None),
        ("пробный прогон завершён", "", "14-base-done"),
    ],
    "guide-ru": [
        ("без вопросов", "", "20-guide"),
    ],
}
SIZES = {"guide-ru": (71, 82)}  # rows, columns; default 32 x 100

# VGA-like palette: dialog's blue screen and grey boxes.
NORMAL = {"black": "#000000", "red": "#aa0000", "green": "#00aa00", "brown": "#aa5500", "blue": "#0000aa",
          "magenta": "#aa00aa", "cyan": "#00aaaa", "white": "#aaaaaa"}
BRIGHT = {"black": "#555555", "red": "#ff5555", "green": "#55ff55", "brown": "#ffff55", "blue": "#5555ff",
          "magenta": "#ff55ff", "cyan": "#55ffff", "white": "#ffffff"}


def colour(name, bright, default):
    if name == "default":
        return default
    if re.fullmatch(r"[0-9a-fA-F]{6}", name):
        return "#" + name
    if name.startswith("bright"):
        return BRIGHT.get(name[6:], default)
    return (BRIGHT if bright else NORMAL).get(name, default)


class Screen(pyte.Screen):
    """pyte erases only the cells a line already holds: with back-colour erase
    (dialog paints its blue screen so) lines not yet written would stay black."""

    def erase_in_display(self, how=0, *args, **kwargs):
        rows = {0: range(self.cursor.y + 1, self.lines), 1: range(self.cursor.y),
                2: range(self.lines), 3: range(self.lines)}.get(how, range(0))
        for y in rows:
            line = self.buffer[y]
            for x in range(self.columns):
                line[x] = self.cursor.attrs
        super().erase_in_display(how, *args, **kwargs)


def to_html(screen, title):
    rows = []
    for y in range(screen.lines):
        line = screen.buffer[y]
        out, run, style = [], "", None
        for x in range(screen.columns):
            ch = line[x]
            fg = colour(ch.fg, ch.bold, "#aaaaaa")
            bg = colour(ch.bg, False, "#000000")
            if ch.reverse:
                fg, bg = bg, fg
            st = f"color:{fg};background:{bg}" + (";font-weight:bold" if ch.bold else "")
            if st != style and run:
                out.append(f'<span style="{style}">{html.escape(run)}</span>')
                run = ""
            style = st
            run += ch.data or " "
        if run:
            out.append(f'<span style="{style}">{html.escape(run)}</span>')
        rows.append("".join(out))
    return ('<!DOCTYPE html><html><head><meta charset="utf-8"><title>%s</title><style>'
            'body{margin:0;background:#000}pre{margin:0;padding:10px;font:15px/1.25 "DejaVu Sans Mono",monospace;'
            'white-space:pre;display:inline-block}span{padding:1px 0}</style></head><body><pre>%s</pre></body></html>'
            % (html.escape(title), "\n".join(rows)))


def main():
    outdir, scenario, cmd = sys.argv[1], sys.argv[2], sys.argv[3:]
    steps = SCENARIOS[scenario]
    rows, cols = SIZES.get(scenario, (32, 100))
    os.makedirs(outdir, exist_ok=True)
    screen = Screen(cols, rows)
    stream = pyte.ByteStream(screen)
    pid, fd = pty.fork()
    if pid == 0:
        # pyte ignores the DEC line-drawing set in UTF-8 mode: boxes in Unicode.
        os.environ.update(TERM="xterm", LINES=str(rows), COLUMNS=str(cols), NCURSES_NO_UTF8_ACS="1")
        os.execvp(cmd[0], cmd)
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))

    ended = False

    def pump(timeout):  # False: nothing came in time, or the program ended
        nonlocal ended
        if ended or not select.select([fd], [], [], timeout)[0]:
            return False
        try:
            data = os.read(fd, 65536)
        except OSError:
            data = b""
        if not data:
            ended = True
            return False
        stream.feed(data)
        return True

    def visible(text):
        return any(text in line for line in screen.display)

    for want, keys, shot in steps:
        deadline = time.time() + 20
        while not visible(want):
            if ended or time.time() > deadline:
                print(f"!! the screen with {want!r} did not appear. The terminal shows:")
                print("\n".join(line.rstrip() for line in screen.display))
                if not ended:
                    os.kill(pid, 9)
                os.waitpid(pid, 0)
                return 2
            pump(0.2)
        while pump(0.3):  # let dialog finish drawing
            pass
        if shot:
            with open(os.path.join(outdir, shot + ".html"), "w", encoding="utf-8") as f:
                f.write(to_html(screen, shot))
            print(f"   shot {shot}")
        for k in keys:
            os.write(fd, k.encode())
            time.sleep(0.02)
    while not ended:
        pump(1)
    _, st = os.waitpid(pid, 0)
    status = os.waitstatus_to_exitcode(st)
    print(f"   {scenario}: exit status {status}")
    return status


if __name__ == "__main__":
    sys.exit(main())
