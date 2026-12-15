#!/bin/sh
# mklive.sh - build a Qxd Linux live medium: one hybrid ISO image for DVDs and
# USB sticks, booting with BIOS and UEFI. Two editions:
#
#   base     qxd-base-x86_64.iso: the console system of live/base.toml, as
#            generation 1 - kernel, runit, network (Ethernet, Wi-Fi), rover,
#            the chroot tools and qxd-install. Build it yourself, like Void.
#   desktop  qxd-desktop-kde-wm-x86_64.iso: live/desktop.toml as generation 2
#            (KDE Plasma, Hyprland, niri, sway, i3 at the SDDM login screen)
#            and base.toml as generation 1, for the rescue entries and the
#            "build it yourself" installation. The generations share every
#            package they have in common: Base costs the medium nothing.
#
# rover builds the generations from one snapshot of the repository, as it
# builds any Qxd system (rover switch). /qxd goes into qxd/live.sfs
# (squashfs); the boot menu picks the generation (qxd.gen=N). The signed
# index of the snapshot goes to repo/: qxd-install installs from the store of
# the live session, offline, and checks every package against that index
# (rover --seed --repo-url).
#
# The boot menu is in Russian (--lang en: English). Limine draws text with a
# code page 437 font; the medium brings its own, Terminus laid out as code
# page 866 (live/boot/qxd-866-8x16.fnt), and the menu text is written in the
# characters that Limine draws with the Cyrillic glyphs of that font.
#
#   sh live/mklive.sh --edition base|desktop --repo URL --key KEY.pub [OPTION...]
#
#   --edition NAME        base or desktop (default desktop)
#   --repo URL            the package repository (https://... or a directory)
#   --key FILE            its public key (rover keygen)
#   --base FILE           system.toml of generation 1 (default live/base.toml)
#   --desktop FILE        system.toml of generation 2 (default live/desktop.toml)
#   --kernel FILE         kernel image; --modules DIR its modules
#                         (default: the kernel of the edition's generation)
#   --limine DIR          limine-bios.sys, limine-bios-cd.bin, limine-uefi-cd.bin,
#                         BOOTX64.EFI and the limine program (default: the limine
#                         package of the edition's generation)
#   --init FILE           a static qxd-live-init (default: the one of the
#                         generation, else built from live/init with $CC)
#   --label LABEL         volume label the live system looks for
#                         (default QXD_BASE or QXD_DESKTOP)
#   --lang ru|en          language of the boot menu (default ru)
#   --cmdline ARGS        added to every boot entry (for example console=ttyS0)
#   --timeout SECONDS     of the boot menu (default 10; no: wait for a choice)
#   --wallpaper FILE      PNG behind the boot menu (default live/boot/wallpaper.png)
#   --pkgs                also put the packages of the repository on the medium
#                         (a directory --repo): offline installs of any profile
#   --work DIR            staging area, kept (default: temporary, removed)
#   -o FILE               the image to write (default: qxd-base-x86_64.iso or
#                         qxd-desktop-kde-wm-x86_64.iso in the current directory)
#
# Needs root (the generations are built as root-owned trees), rover,
# mksquashfs, xorriso, cpio, zstd, b2sum and, for the Russian menu, sed and
# grep that know UTF-8 (C.UTF-8).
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
EDITION=desktop LABEL='' MENU_LANG=ru EXTRA='' TIMEOUT=10 WALLPAPER=$here/boot/wallpaper.png PKGS='' WORK='' OUT=''
FONT=$here/boot/qxd-866-8x16.fnt
while [ $# -gt 0 ]; do
    case $1 in
    --edition) EDITION=$2; shift 2 ;;
    --lang) MENU_LANG=$2; shift 2 ;;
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
if [ -z "$URL" ] || [ -z "$KEY" ]; then die "--repo and --key are needed (see --help)"; fi
[ -f "$KEY" ] || die "no key $KEY"
case $EDITION in
base) MAIN=1 LABEL=${LABEL:-QXD_BASE} OUT=${OUT:-qxd-base-x86_64.iso} ;;
desktop) MAIN=2 LABEL=${LABEL:-QXD_DESKTOP} OUT=${OUT:-qxd-desktop-kde-wm-x86_64.iso} ;;
*) die "--edition: base or desktop" ;;
esac
case $MENU_LANG in ru | en) ;; *) die "--lang: ru or en" ;; esac
[ -f "$BASE" ] || die "no $BASE"
[ "$EDITION" = base ] || [ -f "$DESK" ] || die "no $DESK"
[ "$MENU_LANG" = en ] || [ -f "$FONT" ] || die "no $FONT (python3 live/boot/gen-font.py)"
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

# --- the generations ---------------------------------------------------------------------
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
if [ "$EDITION" = desktop ]; then
    say "generation 2 (Desktop) from $DESK"
    with_repo "$DESK" >"$S/etc/qxd/system.toml"
    "$ROVER" --root "$S" switch >&2
    [ -f "$S/qxd/gens/2/config.toml" ] ||
        die "rover did not build generation 2 (is $DESK a copy of $BASE?)"
fi
[ -f "$S/qxd/gens/1/config.toml" ] || die "rover did not build generation 1"
G=$S/qxd/gens/$MAIN
KVER=$(sed -n 's/^kernel=//p' "$G/meta")

# The keys the medium trusts: the live init puts them into /etc/qxd/keys.
mkdir -p "$S/qxd/live/keys"
cp "$KEY" "$S/qxd/live/keys/"

# --- boot files ------------------------------------------------------------------------
if [ -z "$KERNEL" ]; then
    [ -n "$KVER" ] || die "generation $MAIN has no kernel ([system] kernel)"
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

# m ENGLISH RUSSIAN: a text of the menu in its language. Russian is written
# for the font of the medium: Limine maps every character to a glyph number of
# code page 437, and qxd-866-8x16.fnt has the Cyrillic letters at the numbers
# where code page 866 has them. So a letter becomes the code page 437
# character with its code page 866 number (sed y). Allowed: ASCII, Cyrillic,
# the arrows and the middle dot (same glyphs in both fonts); anything else
# would be drawn as another letter, so it stops the build.
CYR='АБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдежзийклмнопрстуфхцчшщъыьэюяЁё'
CP437='ÇüéâäàåçêëèïîìÄÅÉæÆôöòûùÿÖÜ¢£¥₧ƒáíóúñÑªº¿⌐¬½¼¡«»αßΓπΣσµτΦΘΩδ∞φε∩≡±'
m() {
    if [ "$MENU_LANG" = en ]; then printf '%s' "$1"; return; fi
    if printf '%s' "$2" | LC_ALL=C.UTF-8 grep -q "[^ -~$CYR↑↓←→·]"; then
        die "the boot menu cannot show: $2"
    fi
    printf '%s' "$2" | LC_ALL=C.UTF-8 sed "y/$CYR/$CP437/"
}
entry() { # LEVEL TITLE COMMENT CMDLINE
    printf '%s%s\n    comment: %s\n    protocol: linux\n    path: %s\n    module_path: %s\n    cmdline: %s\n\n' \
        "$1" "$2" "$3" "$K" "$R" "$4"
}
KEYS=$(m "Up/Down select   Enter boot   E edit" "↑↓ выбор   Enter загрузка   E правка")
if [ "$EDITION" = desktop ]; then
    BRAND="Qxd Linux · $(m "desktop" "рабочий стол")      $KEYS"
else
    BRAND="Qxd Linux · Base      $KEYS"
fi
{
    cat <<EOF
# Boot menu of $(basename "$OUT") (written by live/mklive.sh), language: $MENU_LANG.
# Limine's own font is code page 437. For Russian the medium brings
# qxd-866-8x16.fnt (Terminus, code page 866), and the Russian text is written
# with the code page 437 characters whose numbers code page 866 gives to the
# Cyrillic letters: "Çüé" is drawn as the first three letters of the
# Russian alphabet.
# Every file is checked against its BLAKE2b hash (path#hash).
timeout: $TIMEOUT
default_entry: 1
interface_branding: $BRAND
interface_branding_colour: 3cc8ff
interface_help_hidden: yes
interface_help_colour: 7fe3ff
interface_help_colour_bright: e8f6ff
term_foreground: d8f3ff
term_foreground_bright: ffffff
term_background: 40040609
term_background_bright: 1e6fd9
term_palette: 04060b;ff5c7a;3ddc97;ffd166;1e6fd9;b48cff;3cc8ff;d8f3ff
term_palette_bright: 2a3346;ff8fa3;7ef0bf;ffe29a;5b9dff;d0b5ff;8fe3ff;ffffff
EOF
    if [ "$MENU_LANG" = ru ]; then
        cp "$FONT" "$M/boot/limine/qxd-866-8x16.fnt"
        printf 'term_font: boot():/boot/limine/qxd-866-8x16.fnt#%s\nterm_font_size: 8x16\n' \
            "$(b2 "$M/boot/limine/qxd-866-8x16.fnt")"
        printf 'interface_countdown_text: %s\n' "$(m "" "Загрузка через")"
    fi
    [ -z "$WP" ] || printf 'wallpaper: %s\nwallpaper_style: centered\nbackdrop: 04060b\n' "$WP"
    echo
    if [ "$EDITION" = desktop ]; then
        entry / "$(m "Qxd Linux - desktop" "Qxd Linux - рабочий стол")" \
            "$(m "KDE Plasma; Hyprland, niri, sway and i3 at the login screen. To install: the \"Install Qxd\" icon." \
                 "KDE Plasma; Hyprland, niri, sway и i3 - на экране входа. Установка: значок \"Установить Qxd\".")" \
            "$C qxd.gen=2 quiet"
        entry / "$(m "Qxd Linux - safe graphics" "Qxd Linux - безопасная графика")" \
            "$(m "For a black or flickering screen: no GPU driver, the firmware's video mode (nomodeset)." \
                 "Если экран чёрный или мигает: без драйвера видеокарты, видеорежим прошивки (nomodeset).")" \
            "$C qxd.gen=2 nomodeset"
        entry / "$(m "Qxd Linux - copy to RAM" "Qxd Linux - загрузить в память")" \
            "$(m "The whole image goes to RAM, the medium can be removed. Needs RAM: the image plus 256 MiB." \
                 "Образ целиком копируется в память, носитель можно извлечь. Нужно ОЗУ: образ + 256 МиБ.")" \
            "$C qxd.gen=2 qxd.toram"
        printf '/%s\n    comment: %s\n\n' "$(m "Advanced" "Дополнительно")" \
            "$(m "Base console, serial console, rescue shell." "Консоль Base, последовательная консоль, спасательная оболочка.")"
        entry // "$(m "Base - console: network, rover, qxd-install" "Base - консоль: сеть, rover, qxd-install")" \
            "$(m "The minimal system without graphics: partition, install, chroot - like Void Linux." \
                 "Минимальная система без графики: разметка, установка, chroot - как в Void Linux.")" \
            "$C qxd.gen=1"
    else
        entry / "Qxd Linux Base" \
            "$(m "Kernel, runit, network (Ethernet, Wi-Fi), rover, qxd-install. To install: qxd-install." \
                 "Ядро, runit, сеть (Ethernet, Wi-Fi), rover, qxd-install. Установка: qxd-install.")" \
            "$C qxd.gen=1"
        entry / "$(m "Qxd Linux Base - copy to RAM" "Qxd Linux Base - загрузить в память")" \
            "$(m "The whole image goes to RAM, the medium can be removed. Needs RAM: the image plus 256 MiB." \
                 "Образ целиком копируется в память, носитель можно извлечь. Нужно ОЗУ: образ + 256 МиБ.")" \
            "$C qxd.gen=1 qxd.toram"
        printf '/%s\n    comment: %s\n\n' "$(m "Advanced" "Дополнительно")" \
            "$(m "Safe graphics, serial console, rescue shell." "Безопасная графика, последовательная консоль, спасательная оболочка.")"
        entry // "$(m "Safe graphics (nomodeset)" "Безопасная графика (nomodeset)")" \
            "$(m "For a black screen: no GPU driver, the firmware's video mode." \
                 "Если экран чёрный: без драйвера видеокарты, видеорежим прошивки.")" \
            "$C qxd.gen=1 nomodeset"
    fi
    entry // "$(m "Serial console (ttyS0, 115200)" "Последовательная консоль (ttyS0, 115200)")" \
        "$(m "For servers and boards without a screen." "Для серверов и плат без экрана.")" \
        "$C qxd.gen=1 console=tty0 console=ttyS0,115200"
    entry // "$(m "Rescue shell (before any service starts)" "Спасательная оболочка (до запуска сервисов)")" \
        "$(m "A root shell on the console; exit goes on with the boot." \
             "Оболочка root на консоли; exit продолжает загрузку.")" \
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
_gens="1 Base"; [ "$EDITION" = base ] || _gens="1 Base, 2 Desktop"
say "done: $OUT ($(du -h "$OUT" | cut -f1)); edition $EDITION, generations: $_gens; kernel ${MODULES##*/}"
