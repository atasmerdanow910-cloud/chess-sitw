#!/usr/bin/env python3
"""Pictures of the live medium's boot menu, as a person sees it.

QEMU boots the image with a screen (BIOS, then UEFI if OVMF is given);
through QEMU's monitor this script waits for Limine's menu, presses keys and
saves the screen as PNG, scaled 2x with sharp pixels:

    01-menu-bios.png      the menu as it comes up: the first entry, countdown
    02-menu-second.png    arrow down: the second entry (the countdown stops)
    03-menu-advanced.png  "Advanced" opened, its first entry selected
    04-menu-uefi.png      the same menu on UEFI

    python3 live/tests/menu-shots.py IMAGE.iso OUTDIR [OVMF_CODE OVMF_VARS]

SHOT_PREFIX=base- puts a prefix in front of the names (pictures of a second
image in the same directory).

Needs qemu-system-x86_64 and Pillow.
"""
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time

from PIL import Image

BRANDING = (0x3C, 0xC8, 0xFF)  # interface_branding_colour of live/mklive.sh


class VM:
    def __init__(self, iso, tmp, extra=()):
        self.tmp = tmp
        sock = os.path.join(tmp, "monitor")
        accel = "kvm" if os.access("/dev/kvm", os.W_OK) else "tcg"
        self.proc = subprocess.Popen(
            ["qemu-system-x86_64", "-accel", accel, "-M", "q35", "-m", "1G", "-smp", "2",
             "-display", "none", "-vga", "std", "-serial", "null", "-no-reboot",
             "-monitor", f"unix:{sock},server,nowait", "-cdrom", iso, *extra],
            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(200):
            if os.path.exists(sock):
                break
            time.sleep(0.05)
        self.mon = socket.socket(socket.AF_UNIX)
        self.mon.connect(sock)
        self._prompt()

    def _prompt(self):
        buf = b""
        while not buf.endswith(b"(qemu) "):
            chunk = self.mon.recv(4096)
            if not chunk:
                raise RuntimeError("QEMU monitor closed")
            buf += chunk
        return buf

    def cmd(self, line):
        self.mon.sendall(line.encode() + b"\n")
        return self._prompt()

    def screen(self):
        path = os.path.join(self.tmp, "screen.ppm")
        self.cmd(f"screendump {path}")
        with Image.open(path) as im:
            return im.convert("RGB")

    def key(self, name, settle=0.6):
        self.cmd(f"sendkey {name}")
        time.sleep(settle)

    def quit(self):
        try:
            self.cmd("quit")
        except (OSError, RuntimeError):
            pass
        try:
            self.proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            self.proc.kill()


def branded(im):
    """Is Limine's menu up? Its branding line is drawn in BRANDING."""
    w, h = im.size
    top = im.crop((0, 0, w, max(1, h // 6))).getdata()
    return sum(1 for p in top if all(abs(a - b) < 24 for a, b in zip(p, BRANDING))) > 40


def wait_menu(vm, limit=240):
    end = time.time() + limit
    while time.time() < end:
        if vm.proc.poll() is not None:
            raise RuntimeError("QEMU exited before the menu came up")
        im = vm.screen()
        if branded(im):
            time.sleep(1.0)  # let the whole menu be drawn
            return vm.screen()
        time.sleep(0.3)
    raise RuntimeError("no boot menu within %d s" % limit)


def save(im, outdir, name):
    path = os.path.join(outdir, os.environ.get("SHOT_PREFIX", "") + name)
    im.resize((im.width * 2, im.height * 2), Image.NEAREST).save(path, optimize=True)
    print(f"   {path} ({im.width}x{im.height}, saved 2x)")


def main():
    if len(sys.argv) not in (3, 5):
        sys.exit(__doc__)
    iso, outdir = os.path.abspath(sys.argv[1]), sys.argv[2]
    os.makedirs(outdir, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="menu-shots.")
    try:
        vm = VM(iso, tmp)
        try:
            save(wait_menu(vm), outdir, "01-menu-bios.png")
            vm.key("down")
            save(vm.screen(), outdir, "02-menu-second.png")
            # The last top-level entry is "Advanced": open it, select its first entry.
            vm.key("end")
            vm.key("ret")
            vm.key("down")
            save(vm.screen(), outdir, "03-menu-advanced.png")
        finally:
            vm.quit()
        if len(sys.argv) == 5:
            vars_copy = os.path.join(tmp, "vars.fd")
            shutil.copyfile(sys.argv[4], vars_copy)
            vm = VM(iso, tmp, ["-drive", f"if=pflash,format=raw,readonly=on,file={sys.argv[3]}",
                               "-drive", f"if=pflash,format=raw,file={vars_copy}"])
            try:
                save(wait_menu(vm), outdir, "04-menu-uefi.png")
            finally:
                vm.quit()
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
