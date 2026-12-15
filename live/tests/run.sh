#!/bin/sh
# Tests of the live medium: live/mklive.sh builds an image from test packages
# that wrap the real boot pieces (the kernel under test and its modules, a
# Limine build, qxd-boot), and QEMU boots it:
#
#   kernel and initramfs of the medium started by QEMU itself (quick):
#     Desktop (qxd.gen=2) and Base (qxd.gen=1) from a SATA DVD drive, copied
#     to RAM (qxd.toram), from a virtio-scsi DVD drive, from a USB stick, and
#     with no medium at all (the live init waits and says so);
#   the whole image through its own boot loader: BIOS (SeaBIOS) from the DVD
#     and from a USB stick, UEFI (OVMF) from the DVD.
#
# After qxd-live-init and qxd-boot, live-check.c runs as runit-init, prints
# what the boot made and powers the machine off.
#
#   sh live/tests/run.sh BZIMAGE MODDIR LIMINE_BIN
#
# MODDIR: lib/modules/VERSION of "make modules_install" (the modules are
# loaded as they are, compressed and signed); LIMINE_BIN: bin/ of a Limine
# build. SHOTS=DIR: PNG pictures of the boot menu go there (menu-shots.py).
# TEST_KEEP=1 keeps the work directory.
#
# Needs root, qemu-system-x86_64 (KVM when usable), mksquashfs, unsquashfs,
# xorriso, cpio, zstd, b2sum, a C compiler that links statically (ROVER_CC,
# default clang) and, for UEFI, OVMF (OVMF_CODE, OVMF_VARS).
set -u

[ $# -eq 3 ] && [ -f "$1" ] && [ -d "$2/kernel" ] && [ -f "$3/limine-bios.sys" ] ||
    { echo "usage: $0 BZIMAGE MODDIR LIMINE_BIN" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
TOP=$(cd "$HERE/../.." && pwd)
ROVER=$TOP/rover/bin/rover
KIMG=$(cd "$(dirname "$1")" && pwd)/${1##*/}
MOD=$(cd "$2" && pwd)
LIM=$(cd "$3" && pwd)
KVER=${MOD##*/}
OVMF_CODE=${OVMF_CODE:-/usr/share/OVMF/OVMF_CODE_4M.fd}
OVMF_VARS=${OVMF_VARS:-/usr/share/OVMF/OVMF_VARS_4M.fd}
T=$(mktemp -d "${TMPDIR:-/tmp}/qxd-live-test.XXXXXX")
export ROVER_CC="${ROVER_CC:-clang}" ROVER_NOCHECK=1 ROVER_ZSTD_LEVEL=3 ROVER_NO_CHROOT=1 SOURCE_DATE_EPOCH=1765700000
export ROVER_SRCCACHE=$T/src NO_COLOR=1 LANG=C

PASS=0 FAIL=0
cleanup() { [ -n "${TEST_KEEP:-}" ] && echo "work directory kept: $T" || rm -rf "$T"; }
trap cleanup EXIT
ok() { PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$1"; [ ! -s "$T/out" ] || sed 's/^/        | /' "$T/out" | tail -n 25; }
check() { _d=$1; shift; if "$@" >"$T/out" 2>&1; then ok "$_d"; else bad "$_d"; fi; }
section() { printf '\n%s\n' "== $*"; }
# has NAME LINE: the serial log of the last boot has LINE, exactly.
has() { if grep -qxF -- "$2" "$T/serial"; then ok "$1"; else cp "$T/serial" "$T/out"; bad "$1 (no line: $2)"; fi; }
# like NAME REGEX: a line of the last serial log matches REGEX.
like() { if grep -qE -- "$2" "$T/serial"; then ok "$1"; else cp "$T/serial" "$T/out"; bad "$1 (no line like: $2)"; fi; }

for _t in qemu-system-x86_64 mksquashfs unsquashfs xorriso cpio zstd b2sum "$ROVER_CC"; do
    command -v "$_t" >/dev/null || { echo "  skip  (no $_t)"; exit 0; }
done
[ "$(id -u)" = 0 ] || { echo "  skip  (needs root)"; exit 0; }

section "test repository around the real boot pieces"
R=$T/recipes
mkdir -p "$R" "$T/repo/pkgs"
cp -R "$HERE/fixtures/recipes/." "$R/"
cp "$TOP/system/qxd-boot/qxd-boot.c" "$HERE/live-check.c" "$R/live-base/"
cp "$KIMG" "$R/linux/vmlinuz"
mkdir -p "$R/linux/modules"
(cd "$MOD" && find . -path ./build -prune -o -path ./source -prune -o -print | cpio -pdm --quiet "$R/linux/modules")
sed -i "s/@VERSION@/${KVER%%-*}/; s/@KVER@/$KVER/" "$R/linux/QBUILD"
cp -R "$LIM" "$R/limine/bin"
LVER=$("$LIM/limine" --version | sed -n '1s/^Limine \([0-9.]*\).*/\1/p')
sed -i "s/@VERSION@/${LVER:-0}/" "$R/limine/QBUILD"
"$ROVER" keygen "$T/keys" test >"$T/out" 2>&1
check "packages built: kernel $KVER, Limine $LVER, qxd-boot, profiles" sh -c "
    '$ROVER' build -o '$T/repo/pkgs' '$TOP/rover/tests/fixtures/recipes/hostlibc' '$R/linux' '$R/limine' \
        '$R/live-base' '$R/live-desk' '$R/qxd-profiles' && '$ROVER' index '$T/repo' --key '$T/keys/test.key'"

# The two generations of the medium: the real live/base.toml and
# live/desktop.toml name packages of the distribution; these name the test's.
cat >"$T/base.toml" <<'EOF'
[system]
hostname = "qxd-live"
locale = "ru_RU.UTF-8"
kernel = "linux"

[boot]
loader = "none"

[desktop]
profile = "none"
autologin = "live"

[packages]
install = ["qxd-live", "limine"]

[users.live]
full_name = "Live"
groups = ["wheel"]
EOF
sed 's/^profile = "none"/profile = "desk"/' "$T/base.toml" >"$T/desktop.toml"
# qxd-live (autologin, the installer's icon) is a real package; here a stand-in.
mkdir -p "$R/qxd-live"
printf 'name=qxd-live\nversion=1\nrev=1\nsummary="live session (test fixture)"\nlicense=MIT\nbuild_style=meta\n' >"$R/qxd-live/QBUILD"
"$ROVER" build -o "$T/repo/pkgs" "$R/qxd-live" >"$T/out" 2>&1 && "$ROVER" index "$T/repo" --key "$T/keys/test.key" >>"$T/out" 2>&1
check "... and the live session's package" test -f "$T/repo/pkgs/qxd-live-1-1.x86-64.qpkg"

# The Russian boot menu is written for the code page 866 font of the medium
# (live/mklive.sh): ru turns it back into Cyrillic.
CYR='АБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдежзийклмнопрстуфхцчшщъыьэюяЁё'
CP437='ÇüéâäàåçêëèïîìÄÅÉæÆôöòûùÿÖÜ¢£¥₧ƒáíóúñÑªº¿⌐¬½¼¡«»αßΓπΣσµτΦΘΩδ∞φε∩≡±'
ru() { LC_ALL=C.UTF-8 sed "y/$CP437/$CYR/"; }
# titles CONF: the entries of the menu, Cyrillic again, one per line.
titles() { grep '^/' "$1" | ru; }
# menu_checks CONF COUNT: what both editions' menus must be.
menu_checks() {
    check "... Russian: the font of the medium, checked by its hash" sh -c "
        f=\$(sed -n 's|^term_font: boot():\\(/boot/limine/qxd-866-8x16.fnt\\)#.*|\\1|p' '$1')
        h=\$(sed -n 's|^term_font: .*#||p' '$1')
        test -n \"\$f\" && test \"\$(b2sum \"\$(dirname '$1')/../../\$f\" | cut -d' ' -f1)\" = \"\$h\" &&
        test \"\$(stat -c %s \"\$(dirname '$1')/../../\$f\")\" = 4096"
    check "... every character is one the font draws (CP437 numbers, arrows, middle dot)" sh -c "
        grep -v '^#' '$1' | LC_ALL=C.UTF-8 sed 's/[↑↓←→·]//g' | iconv -f UTF-8 -t CP437 >/dev/null"
    check "... no English line: Limine's help hidden, countdown in Russian" sh -c "
        grep -qx 'interface_help_hidden: yes' '$1' &&
        test \"\$(sed -n 's/^interface_countdown_text: //p' '$1' | LC_ALL=C.UTF-8 sed \"y/$CP437/$CYR/\")\" = 'Загрузка через'"
    check "... in the colours of the Qxd mark" sh -c "grep -qx 'interface_branding_colour: 3cc8ff' '$1' && grep -qx 'backdrop: 04060b' '$1'"
    check "... every file with its BLAKE2b hash, and the hashes match ($2 entries)" sh -c "
        d=\$(dirname '$1')/../..
        k=\$(b2sum \"\$d/boot/vmlinuz\" | cut -d' ' -f1) r=\$(b2sum \"\$d/boot/live.img\" | cut -d' ' -f1)
        test \"\$(grep -c \"path: boot():/boot/vmlinuz#\$k\$\" '$1')\" = $2 &&
        test \"\$(grep -c \"module_path: boot():/boot/live.img#\$r\$\" '$1')\" = $2 && ! grep -E '(path|wallpaper|term_font): ' '$1' | grep -v '#'"
}

section "live/mklive.sh --edition desktop"
ISO=$T/qxd-desktop-kde-wm-x86_64.iso W=$T/work
sh "$TOP/live/mklive.sh" --edition desktop --repo "$T/repo" --key "$T/keys/test.pub" --base "$T/base.toml" \
    --desktop "$T/desktop.toml" --cmdline console=ttyS0 --work "$W" -o "$ISO" >"$T/mklive.out" 2>&1
_rc=$?
cp "$T/mklive.out" "$T/out"
check "the image is built" test "$_rc" = 0 -a -s "$ISO"
cp "$T/mklive.out" "$T/out"
check "... generations 1 (Base) and 2 (Desktop) from one snapshot" sh -c "
    test -f '$W/stage/qxd/gens/1/config.toml' && test -f '$W/stage/qxd/gens/2/config.toml' &&
    test \"\$(sed -n 's/^snapshot=//p' '$W/stage/qxd/gens/1/meta')\" = \"\$(sed -n 's/^snapshot=//p' '$W/stage/qxd/gens/2/meta')\""
check "... the generations share the packages they have in common" sh -c "
    test \"\$(stat -c %i '$W/stage/qxd/gens/1/usr/lib/qxd/qxd-boot')\" = \"\$(stat -c %i '$W/stage/qxd/gens/2/usr/lib/qxd/qxd-boot')\""
xorriso -indev "$ISO" -find / -type f 2>/dev/null | tr -d "'" | LC_ALL=C sort >"$T/iso.files"
check "... files of the medium" sh -c "for f in /EFI/BOOT/BOOTX64.EFI /boot/limine/limine-bios-cd.bin /boot/limine/limine-bios.sys \
    /boot/limine/limine-uefi-cd.bin /boot/limine/limine.conf /boot/live.img /boot/vmlinuz /qxd/live.sfs /repo/index /repo/index.sig; do
    grep -qx \"\$f\" '$T/iso.files' || { echo \"missing \$f\"; exit 1; }; done"
check "... volume label QXD_DESKTOP" sh -c "xorriso -indev '$ISO' -pvd_info 2>/dev/null | grep -q '^Volume Id    : QXD_DESKTOP'"
check "... BIOS and UEFI boot images, partition table for USB sticks" sh -c "
    xorriso -indev '$ISO' -report_el_torito plain 2>/dev/null | grep -q 'El Torito boot img :   1  BIOS' &&
    xorriso -indev '$ISO' -report_el_torito plain 2>/dev/null | grep -q 'El Torito boot img :   2  UEFI' &&
    xorriso -indev '$ISO' -report_system_area plain 2>/dev/null | grep -q 'MBR partition table'"
C=$W/medium/boot/limine/limine.conf
titles "$C" >"$T/titles"
check "boot menu in Russian: the desktop first and the default" sh -c "
    head -n 3 '$T/titles' | tr '\\n' '|' | grep -qx '/Qxd Linux - рабочий стол|/Qxd Linux - безопасная графика|/Qxd Linux - загрузить в память|' &&
    grep -qx 'default_entry: 1' '$C'"
check "... the desktop boots generation 2, safe graphics and copy to RAM too" sh -c "
    awk '/^\\/Qxd Linux/ { e++ } e && /cmdline:/ { print; e = 0 }' '$C' | tr '\\n' '|' |
        grep -q 'qxd.live=QXD_DESKTOP console=ttyS0 qxd.gen=2 quiet|.*qxd.gen=2 nomodeset|.*qxd.gen=2 qxd.toram|'"
check "... advanced: the Base console (generation 1), serial console, rescue shell" sh -c "
    grep -qx '/Дополнительно' '$T/titles' && test \"\$(grep -c '^//' '$T/titles')\" = 3 &&
    grep -qx '//Base - консоль: сеть, rover, qxd-install' '$T/titles' &&
    grep -q 'qxd.live=QXD_DESKTOP console=ttyS0 qxd.gen=1\$' '$C' &&
    grep -q 'qxd.gen=1 console=tty0 console=ttyS0,115200' '$C' && grep -q 'qxd.gen=1 qxd.rescue' '$C'"
menu_checks "$C" 6
zstd -dc "$W/medium/boot/live.img" | cpio -t --quiet 2>/dev/null | LC_ALL=C sort >"$T/initrd.files"
check "initramfs: qxd-live-init as /init" grep -qx init "$T/initrd.files"
check "... the modules to find the medium, compressed" sh -c "for m in cdrom sr_mod isofs squashfs xz_dec overlay usb-storage uas virtio_scsi; do
    grep -qx \"lib/modules/\$m.ko.zst\" '$T/initrd.files' || { echo \"missing \$m\"; exit 1; }; done"
zstd -dc "$W/medium/boot/live.img" | (mkdir -p "$T/initrd" && cd "$T/initrd" && cpio -id --quiet 2>/dev/null)
check "... loaded after what they depend on" sh -c "
    awk '{ n[\$0] = NR } END { exit !(n[\"cdrom.ko.zst\"] < n[\"sr_mod.ko.zst\"] && n[\"cdrom.ko.zst\"] < n[\"isofs.ko.zst\"] &&
        n[\"xz_dec.ko.zst\"] < n[\"squashfs.ko.zst\"] && n[\"usb-storage.ko.zst\"] < n[\"uas.ko.zst\"]) }' '$T/initrd/lib/modules/load'"
unsquashfs -l -d '' "$W/medium/qxd/live.sfs" 2>/dev/null | sed 's|^/||' | LC_ALL=C sort >"$T/sfs.files"
check "squashfs: store, generations 1 and 2, the key the medium trusts" sh -c "
    grep -qx 'gens/1/config.toml' '$T/sfs.files' && grep -qx 'gens/2/config.toml' '$T/sfs.files' &&
    grep -qx 'gens/current' '$T/sfs.files' && grep -q '^store/[0-9a-f]*-linux-' '$T/sfs.files' && grep -qx 'live/keys/test.pub' '$T/sfs.files'"
check "... without the download cache and the activation state (every boot activates)" sh -c "
    ! grep -qE '^(cache|state/activated|state/etc-managed|state/services-managed|state/boot)(/|\$)' '$T/sfs.files' &&
    grep -qx 'state/gen-counter' '$T/sfs.files'"
check "... the configs name the repository the image was built from" grep -qx "url = \[\"file://$T/repo\"\]" "$W/stage/qxd/gens/2/config.toml"
check "autologin of the live user on the first console (no display manager here)" test "$(cat "$W/stage/qxd/gens/1/etc/qxd/autologin")" = live
check "a Cyrillic console font for the Russian live session" grep -qx 'FONT=cyr-sun16' "$W/stage/qxd/gens/1/etc/vconsole.conf"

ACCEL=tcg
[ ! -w /dev/kvm ] || ACCEL=kvm
# qemu NAME QEMU-ARGS...: boot; the serial log goes to $T/serial.
qemu() {
    _n=$1; shift
    timeout -s KILL "${BOOT_TIMEOUT:-180}" qemu-system-x86_64 -accel "$ACCEL" -M q35 -m 1G -smp 2 \
        -display none -serial stdio -monitor none -no-reboot "$@" </dev/null >"$T/raw" 2>&1
    _rc=$?
    tr -d '\r' <"$T/raw" >"$T/serial"
    cp "$T/serial" "$T/serial.$_n"
    return $_rc
}
# direct NAME DRIVE-ARGS -- CMDLINE...: the kernel and initramfs of the medium
# started by QEMU, the medium attached as DRIVE-ARGS.
direct() {
    _n=$1; shift
    _a=
    while [ $# -gt 0 ] && [ "$1" != -- ]; do _a="$_a $1"; shift; done
    shift
    # shellcheck disable=SC2086 # the drive arguments are words
    qemu "$_n" -kernel "$W/medium/boot/vmlinuz" -initrd "$W/medium/boot/live.img" \
        -append "console=ttyS0 panic=-1 qxd.live=QXD_DESKTOP $*" $_a
}
# booted NAME GEN: the boot reached live-check and powered off.
booted() {
    if grep -qx LIVE-CHECK-END "$T/serial"; then ok "$1"; else cp "$T/serial" "$T/out"; bad "$1 (no LIVE-CHECK-END)"; fi
}

section "Desktop from a DVD (SATA), kernel started by QEMU ($ACCEL)"
direct desktop -cdrom "$ISO" -- qxd.gen=2
booted "boots to runit-init and powers off"
like "the live init finds the medium by its label" '^qxd-live: medium QXD_DESKTOP on /dev/sr0$'
has "runit-init is PID 1" "pid=1"
has "generation 2 is booted" "booted=../../qxd/gens/2"
has "its packages: the Desktop marker" "desktop-files=present"
has "root is a tmpfs" "fs/=tmpfs"
has "/qxd is an overlay: squashfs below, RAM above" "fs/qxd=overlay"
has "... made read-only by qxd-boot, as on an installed system" "qxd=ro"
has "the rest of the root is writable" "root=writable"
has "/usr follows the booted generation" "usr=run/qxd/booted/usr"
has "/bin -> usr/bin" "bin=usr/bin"
has "the medium: ISO 9660" "fs/run/qxd/live/medium=iso9660"
has "the image: squashfs on a loop device" "fs/run/qxd/live/sqfs=squashfs"
has "system.toml of the live session = config of the booted generation" "config=of-booted-generation"
has "the repository key in /etc/qxd/keys" "keys=test.pub"
has "the signed index on the medium for qxd-install" "repo=index index.sig"
has "the initramfs is gone" "init-gone=yes"
like "modules loaded from the initramfs (compressed, signed)" '^modules=.*( squashfs.* overlay| overlay.* squashfs)'
check "... the kernel did not taint itself loading them" sh -c "! grep -qiE 'module verification failed|tainting kernel|taint' '$T/serial'"

section "Base from a DVD"
direct base -cdrom "$ISO" -- qxd.gen=1
booted "boots to runit-init"
has "generation 1 is booted" "booted=../../qxd/gens/1"
has "without the Desktop packages" "desktop-files=missing"
has "system.toml is generation 1's" "config=of-booted-generation"

section "copy to RAM (qxd.toram)"
direct toram -cdrom "$ISO" -- qxd.gen=2 qxd.toram
booted "boots to runit-init"
like "the image is copied" '^qxd-live: qxd.toram: copying the system to RAM'
has "the medium is let go" "fs/run/qxd/live/medium=none"
has "... the image is read from RAM" "fs/run/qxd/live/ram=tmpfs"
has "... not from the medium" "sfs-on-medium=no"
has "the repository index stays where qxd-install looks" "repo=index index.sig"

section "DVD on virtio-scsi (virtio_scsi from the initramfs)"
direct virtio -device virtio-scsi-pci,id=scsi -drive if=none,id=cd,media=cdrom,file="$ISO" -device scsi-cd,drive=cd -- qxd.gen=2
booted "boots to runit-init"
like "medium found on a SCSI CD drive" '^qxd-live: medium QXD_DESKTOP on /dev/sr0$'
like "virtio_scsi loaded" '^modules=.* virtio_scsi'

section "USB stick (usb-storage from the initramfs)"
direct usb -device qemu-xhci -drive if=none,id=stick,format=raw,readonly=on,file="$ISO" -device usb-storage,drive=stick -- qxd.gen=1
booted "boots to runit-init"
like "medium found on the USB disk" '^qxd-live: medium QXD_DESKTOP on /dev/sd[a-z]$'
has "the medium: ISO 9660 on the whole stick" "fs/run/qxd/live/medium=iso9660"
like "usb_storage loaded" '^modules=.* usb_storage'

section "no medium"
BOOT_TIMEOUT=60 direct nomedium -- qxd.gen=2 qxd.live.wait=2
like "the live init says what it waits for, in English and Russian" 'no medium labelled QXD_DESKTOP yet .*Носитель QXD_DESKTOP не найден'
like "... naming the empty DVD drive" 'block devices: sr0 \(empty\)'
check "... without reading it: no I/O errors on the console" sh -c "! grep -q 'I/O error' '$T/serial'"
check "... and keeps waiting (no panic)" sh -c "! grep -q 'Kernel panic' '$T/serial'"

section "the image's own boot loader: BIOS (SeaBIOS) from the DVD"
qemu bios-dvd -cdrom "$ISO" -boot d
booted "Limine boots the default entry: Desktop"
has "... generation 2" "booted=../../qxd/gens/2"
check "... Limine checked the kernel and initramfs hashes (or it would have stopped)" grep -qx LIVE-CHECK-END "$T/serial"

section "BIOS from a USB stick (the image written to it as it is)"
qemu bios-usb -device qemu-xhci -drive if=none,id=stick,format=raw,readonly=on,file="$ISO" -device usb-storage,drive=stick,bootindex=0
booted "boots"
has "... generation 2" "booted=../../qxd/gens/2"
like "... found on the USB disk" '^qxd-live: medium QXD_DESKTOP on /dev/sd[a-z]$'

section "UEFI (OVMF) from the DVD"
if [ -f "$OVMF_CODE" ] && [ -f "$OVMF_VARS" ]; then
    cp "$OVMF_VARS" "$T/vars.fd"
    qemu uefi -drive if=pflash,format=raw,readonly=on,file="$OVMF_CODE" -drive if=pflash,format=raw,file="$T/vars.fd" -cdrom "$ISO"
    booted "Limine (BOOTX64.EFI from the El Torito image) boots the default entry"
    has "... generation 2" "booted=../../qxd/gens/2"
else
    echo "  skip  (no OVMF: OVMF_CODE, OVMF_VARS)"
fi

section "live/mklive.sh --edition base"
BISO=$T/qxd-base-x86_64.iso BW=$T/work-base
sh "$TOP/live/mklive.sh" --edition base --repo "$T/repo" --key "$T/keys/test.pub" --base "$T/base.toml" \
    --cmdline console=ttyS0 --work "$BW" -o "$BISO" >"$T/out" 2>&1
check "the image is built" test -s "$BISO"
check "... volume label QXD_BASE" sh -c "xorriso -indev '$BISO' -pvd_info 2>/dev/null | grep -q '^Volume Id    : QXD_BASE'"
unsquashfs -l -d '' "$BW/medium/qxd/live.sfs" 2>/dev/null | sed 's|^/||' | LC_ALL=C sort >"$T/bsfs.files"
check "... only generation 1: no Desktop packages on it" sh -c "
    grep -qx 'gens/1/config.toml' '$T/bsfs.files' && ! grep -q '^gens/2' '$T/bsfs.files' && ! grep -q -- '-live-desk-' '$T/bsfs.files'"
check "... smaller than the Desktop image" test "$(stat -c %s "$BISO")" -lt "$(stat -c %s "$ISO")"
BC=$BW/medium/boot/limine/limine.conf
titles "$BC" >"$T/btitles"
check "boot menu: Base first and the default, every entry generation 1" sh -c "
    head -n 1 '$T/btitles' | grep -qx '/Qxd Linux Base' && grep -qx 'default_entry: 1' '$BC' &&
    test \"\$(grep -c 'cmdline: qxd.live=QXD_BASE console=ttyS0 qxd.gen=1' '$BC')\" = 5 && ! grep -q 'qxd.gen=2' '$BC'"
check "... advanced: safe graphics, serial console, rescue shell" sh -c "
    grep -qx '//Безопасная графика (nomodeset)' '$T/btitles' && grep -qx '//Последовательная консоль (ttyS0, 115200)' '$T/btitles' &&
    grep -qx '//Спасательная оболочка (до запуска сервисов)' '$T/btitles'"
menu_checks "$BC" 5
qemu base-bios -cdrom "$BISO" -boot d
booted "BIOS (SeaBIOS): Limine boots the default entry"
has "... generation 1" "booted=../../qxd/gens/1"
like "... the live init finds QXD_BASE" '^qxd-live: medium QXD_BASE on /dev/sr0$'
has "... without the Desktop packages" "desktop-files=missing"
if [ -f "$OVMF_CODE" ] && [ -f "$OVMF_VARS" ]; then
    cp "$OVMF_VARS" "$T/vars.fd"
    qemu base-uefi -drive if=pflash,format=raw,readonly=on,file="$OVMF_CODE" -drive if=pflash,format=raw,file="$T/vars.fd" -cdrom "$BISO"
    booted "UEFI (OVMF): Limine boots the default entry"
    has "... generation 1" "booted=../../qxd/gens/1"
fi

if [ -n "${SHOTS:-}" ]; then
    section "pictures of the boot menus -> $SHOTS"
    check "menu-shots.py: Desktop" python3 "$HERE/menu-shots.py" "$ISO" "$SHOTS" "$OVMF_CODE" "$OVMF_VARS"
    check "menu-shots.py: Base" env SHOT_PREFIX=base- python3 "$HERE/menu-shots.py" "$BISO" "$SHOTS"
fi

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
