"""Drive qxd-install with the real dialog(1) in a pseudo-terminal.

    python3 tui-pty.py QXD-INSTALL [ARGS...]      (needs the pyte module)

The fake dialog in run.sh replays answers but cannot catch an option that the
real dialog rejects or a screen that does not fit. Here every step waits until
its text is on the emulated screen, then types like a person: the beginner
flow in English, password and all. Exit status: that of qxd-install, or 2 if
a screen did not appear.
"""
import fcntl, os, pty, re, select, struct, sys, termios, time

import pyte

ROWS, COLS = 30, 100
DOWN, ENTER = "\x1bOB", "\r"  # keypad mode: curses enables it in dialog

STEPS = [
    ("Language", DOWN + ENTER),  # English
    ("Installation mode", ENTER),  # beginner
    ("Keyboard", ENTER),
    ("Time zone", ENTER),
    ("Install Qxd Linux on", ENTER),
    ("File system", ENTER),
    ("Encrypt the disk", ENTER),  # default: no
    ("Desktop", ENTER),
    ("Your name:", "Ada Lovelace" + ENTER),
    ("Login (latin", ENTER),  # suggested: ada
    ("Password:", "mars" + ENTER),
    ("Again:", "mars" + ENTER),
    ("Computer name", ENTER),
    ("Your system", ENTER),
    ("WILL BE ERASED", "y"),
]

screen = pyte.Screen(COLS, ROWS)
stream = pyte.ByteStream(screen)
out = bytearray()

pid, fd = pty.fork()
if pid == 0:
    os.environ.update(TERM="xterm", LINES=str(ROWS), COLUMNS=str(COLS))
    os.execvp(sys.argv[1], sys.argv[1:])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", ROWS, COLS, 0, 0))


def pump(timeout):
    if not select.select([fd], [], [], timeout)[0]:
        return False
    try:
        data = os.read(fd, 65536)
    except OSError:
        data = b""
    if not data:
        raise EOFError
    out.extend(data)
    stream.feed(data)
    return True


def visible(text):
    return any(text in line for line in screen.display)


status = None
try:
    for n, (text, keys) in enumerate(STEPS, 1):
        end = time.time() + 20
        while not visible(text) and time.time() < end:
            pump(0.2)
        if not visible(text):
            print(f"!! screen {n}: '{text}' did not appear. The terminal shows:")
            print("\n".join(line.rstrip() for line in screen.display))
            status = 2
            break
        while pump(0.3):  # let the widget finish drawing
            pass
        print(f"   screen {n:2}: {text}")
        os.write(fd, keys.encode())
        # The next widget may reuse this one's place: wait for redraw.
        end = time.time() + 1.0
        while time.time() < end:
            pump(0.1)
    while True:
        pump(1.0)
except EOFError:
    pass
if status == 2:
    os.kill(pid, 15)
_, raw = os.waitpid(pid, 0)
if status is None:
    status = os.waitstatus_to_exitcode(raw)
text = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b[()][A-Z0-9]|\x1b[=>]|\r", "", out.decode("utf-8", "replace"))
print("\n".join(text.splitlines()[-12:]))
print(f"== exit status {status}")
sys.exit(status)
