#!/bin/sh
# mklive.sh - build the Qxd Linux live medium: one hybrid ISO image for DVDs
# and USB sticks, booting with BIOS and UEFI.
#
# One store, two generations, one repository:
#
#   generation 1  Base     live/base.toml     console, network, rover, qxd-install
#   generation 2  Desktop  live/desktop.toml  a ready desktop, the same tools
#
# rover builds both from the same snapshot of the repository, as it builds any
# Qxd system (rover switch); the generations share every package they have in
# common. /qxd goes into qxd/live.sfs (squashfs); the boot menu picks the
# generation (qxd.gen=1 or 2). The signed index of the snapshot goes to repo/:
# qxd-install installs from the store of the live session, offline, and checks
# every package against that index (rover --seed --repo-url).
#
#   sh live/mklive.sh --repo URL --key KEY.pub [OPTION...] -o qxd-live.iso
#
#   --repo URL            the package repository (https://... or a directory)
#   --key FILE            its public key (rover keygen)
#   --base FILE           system.toml of generation 1 (default live/base.toml)
#   --desktop FILE        system.toml of generation 2 (default live/desktop.toml)
#   --kernel FILE         kernel image; --modules DIR its modules
#                         (default: the kernel of the Desktop generation)
#   --limine DIR          limine-bios.sys, limine-bios-cd.bin, limine-uefi-cd.bin,
#                         BOOTX64.EFI and the limine program (default: the limine
#                         package of the Desktop generation)
#   --init FILE           a static qxd-live-init (default: the one of the Desktop
#                         generation, else built from live/init with $CC)
#   --label LABEL         volume label the live system looks for (default QXD_LIVE)
#   --cmdline ARGS        added to every boot entry (for example console=ttyS0)
#   --timeout SECONDS     of the boot menu (default 10; no: wait for a choice)
#   --wallpaper FILE      PNG behind the boot menu (default live/boot/wallpaper.png)
#   --pkgs                also put the packages of the repository on the medium
#                         (a directory --repo): offline installs of any profile
#   --work DIR            staging area, kept (default: temporary, removed)
#   -o FILE               the image to write
#
# Needs root (the generations are built as root-owned trees), rover,
# mksquashfs, xorriso, cpio, zstd and b2sum.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
top=$(cd "$here/.." && pwd)
ROVER=${ROVER:-$top/rover/bin/rover}
[ -x "$ROVER" ] || ROVER=$(command -v rover || true)
CC=${CC:-clang}
# Modules the initramfs loads to find and mount the medium; their
# dependencies come along. Drivers built into the kernel are skipped.
LIVE_MODULES=${LIVE_MODULES:-"cdrom sr_mod isofs squashfs overlay usb-storage uas virtio_scsi"}

die() { printf 'mklive: %s\n' "$*" >&2; exit 1; }
say() { printf '==> %s\n' "$*" >&2; }

URL='' KEY='' BASE=$here/base.toml DESK=$here/desktop.toml KERNEL='' MODULES='' LIMINE='' INIT=''
LABEL=QXD_LIVE EXTRA='' TIMEOUT=10 WALLPAPER=$here/boot/wallpaper.png PKGS='' WORK='' OUT=''
while [ $# -gt 0 ]; do
    case $1 in
    --repo) URL=$2; shift 2 ;;
    --key) KEY=$2; shift 2 ;;
    --base) BASE=$2; shift 2 ;;
    --desktop) DESK=$2; shift 2 ;;
    --kernel) KERNEL=$2; shift 2 ;;
    --modules) MODULES=$2; shift 2 ;;
    --limine) LIMINE=$2; shift 2 ;;
    --init) INIT=$2; shift 2 ;;
    --label) LABEL=$2; shift 2 ;;
    --cmdline) EXTRA=$2; shift 2 ;;
    --timeout) TIMEOUT=$2; shift 2 ;;
    --wallpaper) WALLPAPER=$2; shift 2 ;;
    --pkgs) PKGS=1; shift ;;
    --work) WORK=$2; shift 2 ;;
    -o) OUT=$2; shift 2 ;;
    -h | --help) sed -n '2,/^set -eu/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown argument: $1 (see --help)" ;;
    esac
done
[ -n "$URL" ] && [ -n "$KEY" ] && [ -n "$OUT" ] || die "--repo, --key and -o are needed (see --help)"
[ -f "$KEY" ] || die "no key $KEY"
[ -f "$BASE" ] && [ -f "$DESK" ] || die "no $BASE or $DESK"
[ -n "$ROVER" ] || die "rover not found (ROVER=/path/to/rover)"
case $LABEL in *[!A-Z0-9_]* | '') die "--label: capital letters, digits and _ only (ISO 9660), at most 32" ;; esac
[ "${#LABEL}" -le 32 ] || die "--label: at most 32 characters"
case $TIMEOUT in no) ;; *[!0-9]* | '') die "--timeout: whole seconds, or no (wait for a choice)" ;; esac
[ "$(id -u)" = 0 ] || die "run as root: the generations are trees owned by root"
for _t in mksquashfs xorriso cpio zstd b2sum; do
    command -v "$_t" >/dev/null || die "$_t is missing"
done
case $URL in /*) URL=file://$URL ;; esac

if [ -n "$WORK" ]; then
    mkdir -p "$WORK"
    WORK=$(cd "$WORK" && pwd)
    rm -rf "$WORK/stage" "$WORK/medium" "$WORK/initramfs"
else
    WORK=$(mktemp -d "${TMPDIR:-/tmp}/mklive.XXXXXX")
    trap 'rm -rf "$WORK"' EXIT
    trap 'exit 1' INT TERM HUP
fi
S=$WORK/stage M=$WORK/medium I=$WORK/initramfs

# --- the two generations ---------------------------------------------------------------
# The repository is named by the image, not by each system.toml: both
# generations come from the same snapshot, and the live session (and the
# system installed from it) updates from the same mirror.
with_repo() {
    cat "$1"
    grep -q '^\[repo\]' "$1" && return 0
    printf '\n[repo]\nurl = ["%s"]\nkeys = ["/etc/qxd/keys/%s"]\n' "$URL" "${KEY##*/}"
}

say "generation 1 (Base) from $BASE"
"$ROVER" --root "$S" init --repo "$URL" --key "$KEY" >&2
with_repo "$BASE" >"$S/etc/qxd/system.toml"
"$ROVER" --root "$S" switch >&2
say "generation 2 (Desktop) from $DESK"
with_repo "$DESK" >"$S/etc/qxd/system.toml"
"$ROVER" --root "$S" switch >&2
[ -f "$S/qxd/gens/1/config.toml" ] && [ -f "$S/qxd/gens/2/config.toml" ] ||
    die "rover did not build generations 1 and 2 (is one of them a copy of the other?)"
G=$S/qxd/gens/2
KVER=$(sed -n 's/^kernel=//p' "$G/meta")

# The keys the medium trusts: the live init puts them into /etc/qxd/keys.
mkdir -p "$S/qxd/live/keys"
cp "$KEY" "$S/qxd/live/keys/"

# --- boot files ------------------------------------------------------------------------
if [ -z "$KERNEL" ]; then
    [ -n "$KVER" ] || die "the Desktop generation has no kernel ([system] kernel)"
    KERNEL=$G/usr/lib/modules/$KVER/vmlinuz
fi
[ -n "$MODULES" ] || MODULES=$G/usr/lib/modules/$KVER
[ -f "$KERNEL" ] || die "no kernel image $KERNEL"
[ -d "$MODULES/kernel" ] || die "no kernel modules in $MODULES"
[ -n "$LIMINE" ] || LIMINE=$G/usr/share/limine
for _f in limine-bios.sys limine-bios-cd.bin limine-uefi-cd.bin BOOTX64.EFI; do
    [ -f "$LIMINE/$_f" ] || die "no $LIMINE/$_f (--limine DIR)"
done
LIMINE_TOOL=$LIMINE/limine
[ -x "$LIMINE_TOOL" ] || LIMINE_TOOL=$G/usr/bin/limine
[ -x "$LIMINE_TOOL" ] || LIMINE_TOOL=$(command -v limine || true)
[ -n "$LIMINE_TOOL" ] || die "no limine program (it writes the BIOS boot code)"

if [ -z "$INIT" ] && [ -x "$G/usr/lib/qxd/qxd-live-init" ]; then INIT=$G/usr/lib/qxd/qxd-live-init; fi
if [ -z "$INIT" ]; then
    say "building qxd-live-init with $CC"
    # shellcheck disable=SC2086 # CFLAGS is a word list
    $CC ${CFLAGS:-} -static -Os -Wall -Wextra -Werror -o "$WORK/qxd-live-init" "$here/init/qxd-live-init.c"
    INIT=$WORK/qxd-live-init
fi

# --- initramfs: qxd-live-init and the modules it loads ----------------------------------
mkdir -p "$I/lib/modules" "$I/dev" "$I/proc" "$I/sys" "$I/run" "$I/newroot"
install -m 755 "$INIT" "$I/init"
: >"$I/lib/modules/load"
MOD_SEEN=
mod_file() { # NAME: the module file (- and _ are the same in module names)
    find "$MODULES/kernel" \( -name "$(echo "$1" | tr _ -).ko*" -o -name "$(echo "$1" | tr - _).ko*" \) | head -n 1
}
mod_deps() { # FILE: the modules it needs (the depends= of .modinfo)
    case $1 in
    *.zst) zstd -dcq "$1" ;; *.xz) xz -dc "$1" ;; *.gz) gzip -dc "$1" ;; *) cat "$1" ;;
    esac | tr '\0' '\n' | sed -n 's/^depends=//p' | head -n 1 | tr , ' '
}
mod_add() { # NAME: its dependencies first, then itself
    # shellcheck disable=SC3043 # recursive: dash, busybox sh and bash have local
    local _f _d _n
    _n=$(echo "$1" | tr - _)
    case " $MOD_SEEN " in *" $_n "*) return 0 ;; esac
    MOD_SEEN="$MOD_SEEN $_n"
    _f=$(mod_file "$1")
    if [ -z "$_f" ]; then
        grep -q -e "/$1\.ko\$" -e "/$(echo "$1" | tr _ -)\.ko\$" -e "/$_n\.ko\$" "$MODULES/modules.builtin" 2>/dev/null ||
            die "kernel module $1 is neither in $MODULES nor built into the kernel"
        return 0
    fi
    for _d in $(mod_deps "$_f"); do mod_add "$_d"; done
    cp "$_f" "$I/lib/modules/"
    echo "${_f##*/}" >>"$I/lib/modules/load"
}
for _m in $LIVE_MODULES; do mod_add "$_m"; done
say "initramfs: qxd-live-init and $(wc -l <"$I/lib/modules/load" | tr -d ' ') modules: $(tr '\n' ' ' <"$I/lib/modules/load")"
mkdir -p "$M/boot/limine" "$M/EFI/BOOT" "$M/qxd" "$M/repo"
(cd "$I" && find . | LC_ALL=C sort | cpio -o -H newc -R 0:0 --quiet) | zstd -q -19 -T0 >"$M/boot/live.img"
cp "$KERNEL" "$M/boot/vmlinuz"

# --- the system image and the repository index -------------------------------------------
# Left out: the download cache, and the state that says which generation's
# /etc, users and services were applied: the root of a live session starts
# empty, so `rover activate` must apply them at every boot.
say "squashfs of /qxd ($(du -sh "$S/qxd" | cut -f1))"
mksquashfs "$S/qxd" "$M/qxd/live.sfs" -noappend -quiet -comp zstd -Xcompression-level 19 -b 1M \
    -e cache state/activated state/etc-managed state/services-managed state/boot state/lock state/journal >&2
cp "$S/qxd/cache/repo/index" "$S/qxd/cache/repo/index.sig" "$M/repo/"
if [ -n "$PKGS" ]; then
    case $URL in file://*) ;; *) die "--pkgs needs --repo to be a directory" ;; esac
    say "packages of the repository onto the medium"
    cp -r "${URL#file://}/pkgs" "$M/repo/"
fi

# --- boot menu ---------------------------------------------------------------------------
cp "$LIMINE/limine-bios.sys" "$LIMINE/limine-bios-cd.bin" "$LIMINE/limine-uefi-cd.bin" "$M/boot/limine/"
cp "$LIMINE/BOOTX64.EFI" "$M/EFI/BOOT/"
b2() { b2sum "$1" | cut -d' ' -f1; }
K="boot():/boot/vmlinuz#$(b2 "$M/boot/vmlinuz")"
R="boot():/boot/live.img#$(b2 "$M/boot/live.img")"
WP=
if [ -n "$WALLPAPER" ] && [ -f "$WALLPAPER" ]; then
    cp "$WALLPAPER" "$M/boot/limine/wallpaper.png"
    WP="boot():/boot/limine/wallpaper.png#$(b2 "$M/boot/limine/wallpaper.png")"
fi
C="qxd.live=$LABEL${EXTRA:+ $EXTRA}"
entry() { # LEVEL TITLE COMMENT CMDLINE
    printf '%s%s\n    comment: %s\n    protocol: linux\n    path: %s\n    module_path: %s\n    cmdline: %s\n\n' \
        "$1" "$2" "$3" "$K" "$R" "$4"
}
{
    cat <<EOF
# Boot menu of the Qxd Linux live medium (written by live/mklive.sh).
# Limine draws text with the code page 437 font: no Cyrillic here. The
# system itself greets in Russian or English.
# Every file is checked against its BLAKE2b hash (path#hash).
timeout: $TIMEOUT
default_entry: 1
interface_branding: Qxd Linux live
interface_branding_colour: e0703a
interface_help_colour: 8fb573
term_foreground: e8e2dc
term_background: 30140f0c
EOF
    [ -z "$WP" ] || printf 'wallpaper: %s\nwallpaper_style: centered\nbackdrop: 140f0c\n' "$WP"
    echo
    entry / "Qxd Linux - Desktop (ready system, install in one click)" \
        "Graphical desktop with network, sound and a browser; the installer asks only for a disk, a name and a password." \
        "$C qxd.gen=2 quiet"
    entry / "Qxd Linux - Base (console, build it yourself)" \
        "Minimal system: kernel, runit, network, rover. Partition, install packages and chroot - like Void Linux." \
        "$C qxd.gen=1"
    echo "/Advanced options"
    echo "    comment: Safe graphics, copy to RAM, serial console, rescue shell."
    echo
    entry // "Desktop - safe graphics (nomodeset)" "For black screens: the firmware framebuffer, no GPU driver." \
        "$C qxd.gen=2 nomodeset"
    entry // "Desktop - copy to RAM (the medium can be removed)" "Needs RAM for the whole image plus 256 MiB." \
        "$C qxd.gen=2 qxd.toram"
    entry // "Base - copy to RAM (the medium can be removed)" "Needs RAM for the whole image plus 256 MiB." \
        "$C qxd.gen=1 qxd.toram"
    entry // "Base - serial console (ttyS0, 115200)" "For servers and boards without a screen." \
        "$C qxd.gen=1 console=tty0 console=ttyS0,115200"
    entry // "Rescue shell (Base, before any service starts)" "A root shell on the console; exit continues the boot." \
        "$C qxd.gen=1 qxd.rescue"
} >"$M/boot/limine/limine.conf"

# --- the image ---------------------------------------------------------------------------
say "ISO image $OUT"
mkdir -p "$(dirname "$OUT")"
rm -f "$OUT"
xorriso -as mkisofs -quiet -R -r -J -V "$LABEL" -o "$OUT" \
    -b boot/limine/limine-bios-cd.bin -no-emul-boot -boot-load-size 4 -boot-info-table \
    --efi-boot boot/limine/limine-uefi-cd.bin -efi-boot-part --efi-boot-image \
    --protective-msdos-label "$M" >&2
# Boot code for BIOS machines that start the image from a USB stick.
"$LIMINE_TOOL" bios-install "$OUT" >&2
say "done: $OUT ($(du -h "$OUT" | cut -f1)); generations: 1 Base, 2 Desktop; kernel ${MODULES##*/}"
