#!/bin/sh
# Tests of qxd-install: hardware probing on fake machines, plan validation,
# the text UI with replayed answers, dry runs, and a real installation onto
# a disk image (loop device, Btrfs, ESP) with the rover fixture repository.
#
#   sh installer/tests/run.sh        (root; TEST_KEEP=1 keeps the work dir)
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
QI=$HERE/../qxd-install
ROVER=$HERE/../../rover/bin/rover
FX=$HERE/../../rover/tests/fixtures/recipes
EX=$HERE/../examples
T=$(mktemp -d "${TMPDIR:-/tmp}/qxd-install-test.XXXXXX")
export QI_SYS=$HERE/machine/sys QI_PROC=$HERE/machine/proc NO_COLOR=1 LANG=C QI_LOG=$T/install.log
export QI_DISKS="/dev/vda 21474836480 QEMU HARDDISK" DIALOG=$HERE/fake-dialog QI_TEST=1
# No live session, live medium or seed store unless a test makes one.
export QI_SEED= QI_LIVE_CONFIG=$T/live/config.toml QI_MEDIUM_REPO=file://$T/medium/repo
export ROVER_CC="${ROVER_CC:-clang}" ROVER_NOCHECK=1 ROVER_ZSTD_LEVEL=3 ROVER_NO_CHROOT=1 SOURCE_DATE_EPOCH=1765700000
export ROVER_SRCCACHE=$T/src

PASS=0 FAIL=0
cleanup() {
    if mountpoint -q "$T/target" 2>/dev/null; then umount -R "$T/target" 2>/dev/null; fi
    for _l in $(losetup -j "$T/disk.img" 2>/dev/null | cut -d: -f1); do losetup -d "$_l" 2>/dev/null; done
    [ -n "${TEST_KEEP:-}" ] || rm -rf "$T"
}
trap cleanup EXIT

ok() { PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$1"; [ ! -s "$T/out" ] || sed 's/^/        | /' "$T/out" | tail -n 15; }
check() { _d=$1; shift; if "$@" >"$T/out" 2>&1; then ok "$_d"; else bad "$_d"; fi; }
refuse() {
    _d=$1 _p=$2; shift 2
    if "$@" >"$T/out" 2>&1; then bad "$_d (it succeeded)"
    elif grep -q -- "$_p" "$T/out"; then ok "$_d"
    else bad "$_d (no \"$_p\" in the output)"; fi
    cp "$T/out" "$T/refused"
}
has() { grep -q -- "$2" "$1"; }
section() { printf '\n%s\n' "== $*"; }
# machine NAME: a copy of the fake machine to modify
machine() { rm -rf "${T:?}/$1"; cp -a "$HERE/machine" "$T/$1"; }

section "hardware probe"
"$QI" --probe >"$T/probe" 2>&1
check "UEFI" has "$T/probe" '^boot=uefi$'
check "x86-64-v3 from CPU flags" has "$T/probe" '^isa=x86-64-v3$'
check "AES-NI" has "$T/probe" '^aes=1$'
check "Intel GPU" has "$T/probe" '^gpu=intel$'
check "Wi-Fi and SOF firmware" has "$T/probe" '^fw=intel-wifi intel-sof$'
check "laptop and bluetooth" sh -c "grep -q '^laptop=true' '$T/probe' && grep -q '^bluetooth=true' '$T/probe'"
check "disk list" has "$T/probe" '^disk=/dev/vda 20.0 GiB QEMU HARDDISK$'
machine old
sed -i 's/ avx2//; s/ aes//' "$T/old/proc/cpuinfo"; rm -rf "$T/old/sys/firmware/efi"
QI_SYS=$T/old/sys QI_PROC=$T/old/proc "$QI" --probe >"$T/probe.old" 2>&1
check "old CPU: x86-64 baseline, BIOS, no AES" sh -c "grep -q '^isa=x86-64$' '$T/probe.old' && grep -q '^boot=bios$' '$T/probe.old' && grep -q '^aes=0$' '$T/probe.old'"

section "plans and system.toml"
"$QI" --plan "$EX/desktop.toml" --dry-run --print-system >"$T/sys1" 2>&1
check "system.toml: detected hardware" sh -c "grep -qx 'gpu = \[\"intel\"\]' '$T/sys1' && grep -qx 'firmware = \[\"intel-wifi\", \"intel-sof\"\]' '$T/sys1' && grep -qx 'laptop = true' '$T/sys1'"
check "system.toml: ISA and profile" sh -c "grep -qx 'isa = \"x86-64-v3\"' '$T/sys1' && grep -qx 'profile = \"plasma\"' '$T/sys1'"
check "system.toml: the mirror of the plan, not the medium" grep -qx 'url = \["https://repo.example/qxd"\]' "$T/sys1"
check "system.toml passes rover check" "$ROVER" --config "$T/sys1" --profiles "$HERE/../../profiles" check
"$QI" --plan "$EX/base-luks-ext4.toml" --dry-run --print-system >"$T/sys2" 2>&1
check "base: kernel, channel, services, packages" sh -c "grep -qx 'kernel = \"linux-lts\"' '$T/sys2' && grep -qx 'channel = \"testing\"' '$T/sys2' && grep -qx 'enable = \[\"sshd\", \"chronyd\"\]' '$T/sys2' && grep -qx 'install = \[\"git\", \"neovim\", \"htop\"\]' '$T/sys2'"
"$QI" --plan "$EX/base-luks-ext4.toml" --dry-run >"$T/dry2" 2>&1
check "base dry run: AES-XTS with AES-NI" has "$T/dry2" 'luksFormat .*--cipher aes-xts-plain64 --key-size 512'
check "base dry run: swap file, mount options" sh -c "grep -q 'fallocate -l 8192M' '$T/dry2' && grep -q 'mount -o noatime,commit=60 /dev/mapper/qxdroot' '$T/dry2'"
check "dry run changes nothing" has "$T/dry2" 'dry run finished'
QI_SYS=$T/old/sys QI_PROC=$T/old/proc "$QI" --plan "$EX/base-luks-ext4.toml" --dry-run >"$T/dry3" 2>&1
check "no AES-NI: Adiantum" has "$T/dry3" '--cipher xchacha12,aes-adiantum-plain64 --key-size 256'
check "BIOS machine: limine bios-install" has "$T/dry3" 'limine bios-install /dev/sda'
"$QI" --plan "$EX/desktop.toml" --dry-run >"$T/dry1" 2>&1
check "desktop dry run: btrfs subvolumes" sh -c "grep -c 'btrfs -q subvolume create' '$T/dry1' | grep -qx 5"
check "desktop dry run: ESP and root partitions" sh -c "grep -q 'mkfs.fat -F 32 -n QXD-ESP /dev/nvme0n1p2' '$T/dry1' && grep -q 'mkfs.btrfs -q -f -L qxd-root /dev/nvme0n1p3' '$T/dry1'"
check "desktop dry run: packages from the medium, checked offline first" sh -c "grep -q -- '--repo-url file://$T/medium/repo switch --dry-run --offline' '$T/dry1' && grep -q -- '--repo-url file://$T/medium/repo switch$' '$T/dry1'"

bad_plan() { sed "$1" "$EX/desktop.toml" >"$T/bad.toml"; }
bad_plan 's/^name = "alex"/name = "Alex!"/'
refuse "bad user name" "user.name" "$QI" --plan "$T/bad.toml" --dry-run
bad_plan 's/^password_hash = .*/password_hash = "secret"/'
refuse "plain-text password" "crypt(3) hash is required" "$QI" --plan "$T/bad.toml" --dry-run
bad_plan 's/^password_hash = "\(.*\)"/password_hash = "\1:0:0::::::"\nroot_password_hash = "$6$x$y\\\\n"/'
refuse "hash that would break /etc/shadow" "user.password_hash" "$QI" --plan "$T/bad.toml" --dry-run
check "... the root hash is checked too" has "$T/refused" "user.root_password_hash"
bad_plan 's|^timezone = .*|timezone = "../../etc/shadow"|'
refuse "time zone outside zoneinfo" '"system.timezone" = "../../etc/shadow" is not a valid value' "$QI" --plan "$T/bad.toml" --dry-run
bad_plan 's/^profile = .*/profile = "windows"/'
refuse "unknown profile" "unknown profile windows" "$QI" --plan "$T/bad.toml" --dry-run
bad_plan 's/^wipe = true/wipe = false/'
refuse "existing partitions need root_partition" "install.root_partition" "$QI" --plan "$T/bad.toml" --dry-run
bad_plan 's/^filesystem = .*/filesystem = "ntfs"/'
refuse "schema: file system" "allowed: btrfs ext4 xfs" "$QI" --plan "$T/bad.toml" --dry-run
bad_plan 's/^source = .*/source = "floppy"/'
refuse "schema: package source" "allowed: medium network" "$QI" --plan "$T/bad.toml" --dry-run
bad_plan 's|^disk = .*|disk = "/dev/qxd-test-no-such-disk"|'
refuse "source = medium without a medium (real run)" "install.source" "$QI" --plan "$T/bad.toml" --yes

section "manual installation (--guide, 3 on the start screen)"
# The paths of a live system: the long work paths of this test would not fit.
QI_MEDIUM_REPO=file:///run/qxd/live/medium/repo "$QI" --guide >"$T/guide.en" 2>&1
QI_MEDIUM_REPO=file:///run/qxd/live/medium/repo LANG=ru_RU.UTF-8 "$QI" --guide >"$T/guide.ru" 2>&1
check "8 steps, in English and in Russian" sh -c "for l in en ru; do test \$(grep -c '^[1-8]\. ' '$T/guide.'\$l) -eq 8 || exit 1; done"
check "fits a text console of 80 columns" sh -c "for l in en ru; do test \$(LC_ALL=C.UTF-8 wc -L <'$T/guide.'\$l) -le 80 || exit 1; done"
check "the same tools as the installer: genfstab, rover with the seed, chroot" sh -c "grep -q 'qxd-genfstab /mnt > /mnt/etc/fstab' '$T/guide.en' && grep -q 'rover --root /mnt --seed /qxd/store switch' '$T/guide.en' && grep -q '^     qxd-chroot /mnt' '$T/guide.en'"
check "Cyrillic names give latin logins" test "$(printf 'Алексей Ёжиков Щукина' | LC_ALL=C sed -f "$HERE/../share/translit.sed")" = "Aleksey Yozhikov Shchukina"

section "text UI: start screen and the ready system (replayed answers)"
# tags of the menus whose title is $2, from the fake dialog's log $1
tags() { awk -F'\t' -v t="$2" '$1 == "menu" && $2 == t { print $3 }' "$1"; }
cat >"$T/answers.desktop" <<'EOF'
L
1
/dev/vda
Алексей Тест
alex
secret1
secret2
secret
secret
encrypt
mars
mars
desktop
lxqt
install
EOF
FAKE_DIALOG_ANSWERS=$T/answers.desktop FAKE_DIALOG_LOG=$T/dialog.log \
    "$QI" --dry-run --save-plan "$T/plan.desktop" >"$T/tui1" 2>&1
cp "$T/tui1" "$T/out"
check "L switches to Russian; the ready system completes (dry run)" has "$T/tui1" 'пробный прогон завершён'
check "start screen: ready system, build it yourself, by hand, language" sh -c "awk -F'\t' '\$3 == \"1 2 3 L\"' '$T/dialog.log' | wc -l | grep -qx 2"
check "three numbered screens" sh -c "for s in 1/3 2/3 3/3; do grep -q \"\$s\" '$T/dialog.log' || exit 1; done"
check "password mismatch is caught" sh -c "grep -c '^msgbox' '$T/dialog.log' | grep -qx 1"
tags "$T/dialog.log" 'Рабочий стол' >"$T/tags"
check "weak machine (3 GiB): light desktops first" grep -q '^xfce lxqt mate .* plasma gnome$' "$T/tags"
check "plan: mode, disk, fs, desktop, keymap" sh -c "grep -qx 'mode = \"desktop\"' '$T/plan.desktop' && grep -qx 'disk = \"/dev/vda\"' '$T/plan.desktop' && grep -qx 'filesystem = \"btrfs\"' '$T/plan.desktop' && grep -qx 'profile = \"lxqt\"' '$T/plan.desktop' && grep -qx 'keymap = \"ru\"' '$T/plan.desktop'"
check "plan: encryption on, the computer named after the user" sh -c "grep -qx 'encrypt = true' '$T/plan.desktop' && grep -qx 'hostname = \"alex-pc\"' '$T/plan.desktop'"
H=$(sed -n 's/^password_hash = "\(.*\)"$/\1/p' "$T/plan.desktop")
S=$(printf '%s' "$H" | cut -d'$' -f3)
check "plan: password stored only as a SHA-512 crypt hash" test "$(printf 'secret\n' | openssl passwd -6 -salt "$S" -stdin)" = "$H"
check "plan: no plain password or passphrase" sh -c "! grep -q 'secret\|mars' '$T/plan.desktop'"
check "plan: release key of the live medium" grep -qx 'key = "/usr/share/qxd/keys/qxd.pub"' "$T/plan.desktop"
check "the disk passphrase goes to cryptsetup as a key file" has "$T/tui1" 'luksFormat .*--key-file .*/luks.key /dev/vda3'
check "saved plan replays" "$QI" --plan "$T/plan.desktop" --dry-run

# A live session (its system.toml) and a live medium (a repository index).
mkdir -p "$T/live" "$T/medium/repo"
: >"$T/medium/repo/index"
cat >"$T/live/config.toml" <<'EOF'
[desktop]
profile = "plasma"

[packages]
install = ["qxd-live", "firefox"]

[repo]
url = ["https://mirror.example/qxd"]
EOF
printf '1\n/dev/vda\nAda Lovelace\nada\npw\npw\ninstall\n' >"$T/answers.live"
rm -f "$T/dialog.log" "$T/dialog.log.n"
FAKE_DIALOG_ANSWERS=$T/answers.live FAKE_DIALOG_LOG=$T/dialog.log \
    "$QI" --dry-run --save-plan "$T/plan.live" >"$T/tui.live" 2>&1
cp "$T/tui.live" "$T/out"
check "live session: its desktop and packages are the defaults (not qxd-live)" sh -c "grep -qx 'profile = \"plasma\"' '$T/plan.live' && grep -qx 'install = \[\"firefox\"\]' '$T/plan.live'"
check "live medium: the packages come from it, checked offline first" sh -c "grep -qx 'source = \"medium\"' '$T/plan.live' && grep -q -- '--repo-url file://$T/medium/repo switch --dry-run --offline' '$T/tui.live'"
check "the new system keeps the mirror of the live session" grep -qx 'url = "https://mirror.example/qxd"' "$T/plan.live"
rm -rf "$T/live" "$T/medium"

printf 'L\n<cancel>\n' >"$T/answers.cancel"
rm -f "$T/dialog.log" "$T/dialog.log.n"
FAKE_DIALOG_ANSWERS=$T/answers.cancel FAKE_DIALOG_LOG=$T/dialog.log "$QI" >"$T/out.c" 2>&1
check "cancel leaves everything untouched" sh -c "grep -q 'ничего не изменено' '$T/out.c'"
printf '3\n' >"$T/answers.shell"
rm -f "$T/dialog.log" "$T/dialog.log.n"
FAKE_DIALOG_ANSWERS=$T/answers.shell FAKE_DIALOG_LOG=$T/dialog.log "$QI" >"$T/out.s" 2>&1
check "3 (by hand) prints the guide and leaves" sh -c "grep -q 'manual installation' '$T/out.s' && grep -q 'qxd-install --guide | less' '$T/out.s'"

section "text UI: build it yourself (Base, replayed answers)"
cat >"$T/answers.base" <<'EOF'
2
Install
Disk
/dev/vda
manual
/dev/vda3
/dev/vda1
no
Filesystem
ext4
zram+file
Encryption
diskpass
diskpass
Desktop
sway
UserAccount
Dev Eloper
dev
pw
pw
Hostname
devbox
Kernel
linux-lts
bleeding
x86-64
Packages
git htop
Services
sshd
Install
no
yes
Chroot
Finish
EOF
rm -f "$T/dialog.log" "$T/dialog.log.n"
FAKE_DIALOG_ANSWERS=$T/answers.base FAKE_DIALOG_LOG=$T/dialog.log \
    "$QI" --dry-run --save-plan "$T/plan.base" >"$T/tui2" 2>&1
cp "$T/tui2" "$T/out"
check "base flow completes (dry run)" has "$T/tui2" 'dry run finished'
tags "$T/dialog.log" 'Qxd Base: build it yourself' | head -n 1 >"$T/tags"
check "the menu of void-installer's kind, any order" grep -qx 'Keyboard Network Source Hostname Locale Timezone RootPassword UserAccount Disk Filesystem Encryption Kernel Desktop Packages Services Install Exit' "$T/tags"
check "Install before a disk and a login is explained, not done" grep -q '^msgbox	Not yet' "$T/dialog.log"
check "plan: mode base, existing partitions" sh -c "grep -qx 'mode = \"base\"' '$T/plan.base' && grep -qx 'wipe = false' '$T/plan.base' && grep -qx 'root_partition = \"/dev/vda3\"' '$T/plan.base' && grep -qx 'format_esp = false' '$T/plan.base'"
check "plan: kernel, channel, ISA, swap, desktop, packages, services" sh -c "grep -qx 'kernel = \"linux-lts\"' '$T/plan.base' && grep -qx 'channel = \"bleeding\"' '$T/plan.base' && grep -qx 'isa = \"x86-64\"' '$T/plan.base' && grep -qx 'swap = \"zram+file\"' '$T/plan.base' && grep -qx 'profile = \"sway\"' '$T/plan.base' && grep -qx 'install = \[\"git\", \"htop\"\]' '$T/plan.base' && grep -qx 'enable = \[\"sshd\"\]' '$T/plan.base'"
check "the existing ESP is kept" sh -c "! grep -q 'mkfs.fat' '$T/tui2'"
check "encryption with the entered passphrase as a key file" has "$T/tui2" 'luksFormat .*--key-file .*/luks.key /dev/vda3'
check "after the install: a shell inside the new system, then unmount" sh -c "awk '/qxd-chroot \/mnt\/qxd\$/ { c = NR } /umount -R \/mnt\/qxd/ { u = NR } END { exit !(c && u > c) }' '$T/tui2'"

printf 'RootPassword\nrootpw\nrootpw\nDisk\n/dev/vda\nauto\nInstall\nno\nyes\nFinish\n' >"$T/answers.root"
rm -f "$T/dialog.log" "$T/dialog.log.n"
FAKE_DIALOG_ANSWERS=$T/answers.root FAKE_DIALOG_LOG=$T/dialog.log \
    "$QI" --base --dry-run --save-plan "$T/plan.root" >"$T/tui3" 2>&1
cp "$T/tui3" "$T/out"
check "--base starts at the Base menu; only a root password: completes" sh -c "! awk -F'\t' '\$3 == \"1 2 3 L\"' '$T/dialog.log' | grep -q . && grep -q 'dry run finished' '$T/tui3'"
check "... no user, the root password as a hash, a console system" sh -c "grep -qx 'name = \"\"' '$T/plan.root' && grep -q '^root_password_hash = \"[\$]6[\$]' '$T/plan.root' && grep -qx 'profile = \"minimal\"' '$T/plan.root'"
check "... and no [users] in its system.toml" sh -c "'$QI' --plan '$T/plan.root' --dry-run --print-system >'$T/sys.root' && ! grep -q '^\[users\.' '$T/sys.root'"

section "text UI with the real dialog(1) in a terminal"
PY=${TEST_PYTHON:-python3}
if command -v dialog >/dev/null && "$PY" -c 'import pyte' 2>/dev/null; then
    for s in desktop-ru base-ru; do
        LANG=C.UTF-8 DIALOG=dialog "$PY" "$HERE/screens.py" "$T/screens" "$s" "$QI" --dry-run >"$T/pty.out" 2>&1
        cp "$T/pty.out" "$T/out"
        check "$s: every screen appears and is answered by keys; dry run finished" has "$T/pty.out" "^   $s: exit status 0"
    done
else
    echo "  skip  (needs dialog and the Python module pyte; TEST_PYTHON=/path/to/python)"
fi

section "real installation onto a disk image"
if [ "$(id -u)" != 0 ] || ! command -v mkfs.btrfs >/dev/null || ! command -v losetup >/dev/null; then
    echo "  skip  (needs root, losetup and btrfs-progs)"
else
    REPO=$T/repo
    mkdir -p "$REPO/pkgs"
    "$ROVER" keygen "$T/keys" test >/dev/null 2>&1
    "$ROVER" build -o "$REPO/pkgs" "$FX/hostlibc" "$FX/libgreet" "$FX/qxd-base" "$FX/linux" "$FX/limine" \
        "$FX/qxd-profiles" "$FX/cachegen" >"$T/out" 2>&1 && "$ROVER" index "$REPO" --key "$T/keys/test.key" >>"$T/out" 2>&1 &&
        "$ROVER" build -o "$REPO/pkgs" --repo "$REPO" "$FX/hello" >>"$T/out" 2>&1 &&
        "$ROVER" index "$REPO" --key "$T/keys/test.key" >>"$T/out" 2>&1
    check "fixture repository" test -f "$REPO/index.sig"
    machine vm
    echo 0x1af4 >"$T/vm/sys/bus/pci/devices/0000:00:02.0/vendor"
    rm -rf "$T/vm/sys/bus/pci/devices/0000:00:14.3" "$T/vm/sys/bus/pci/devices/0000:00:1f.3" \
        "$T/vm/sys/class/bluetooth/hci0" "$T/vm/sys/class/power_supply/BAT0"
    sed -i 's/GenuineIntel/QxdTestCPU/' "$T/vm/proc/cpuinfo"
    truncate -s 3G "$T/disk.img"
    L=$(losetup -f --show "$T/disk.img")
    HASH=$(printf 'mars\n' | openssl passwd -6 -stdin)
    cat >"$T/plan.real" <<EOF
[install]
mode = "desktop"
disk = "$L"
filesystem = "btrfs"
esp_size_mib = 128
swap = "zram+file"
swapfile_mib = 64

[system]
hostname = "phobos"
timezone = "UTC"

[desktop]
profile = "tiny"

[user]
name = "tester"
full_name = "Test User"
password_hash = "$HASH"

[repo]
url = "$REPO"
key = "$T/keys/test.pub"
EOF
    # The kernel of a build container may lack vfat: stage the ESP and write
    # it with mtools (the files are checked inside the FAT image below).
    grep -qw vfat /proc/filesystems || export QI_ESP_MTOOLS=1
    export QI_SYS=$T/vm/sys QI_PROC=$T/vm/proc QI_LOOP_IMAGE=$T/disk.img QI_TARGET=$T/target QI_NO_NVRAM=1
    refuse "a real run needs --yes" "add --yes" "$QI" --plan "$T/plan.real" --profiles "$FX/qxd-profiles/profiles"
    check "... and the disk stays untouched" cmp -s -n 4194304 "$T/disk.img" /dev/zero
    QI_KEEP_MOUNTED=1 "$QI" --plan "$T/plan.real" --yes --profiles "$FX/qxd-profiles/profiles" >"$T/real.out" 2>&1
    cp "$T/real.out" "$T/out"
    check "installation succeeds" has "$T/real.out" 'Qxd Linux is installed'
    R=$T/target
    check "generation 1 is current" test "$(readlink "$R/qxd/gens/current")" = 1
    check "program from the installed generation runs" sh -c "LD_LIBRARY_PATH='$R/usr/lib' '$R/usr/bin/hello' Phobos | grep -qx 'Hello, Phobos, from libgreet 1.0'"
    check "btrfs subvolumes" sh -c "btrfs subvolume list '$R' | awk '{print \$NF}' | LC_ALL=C sort | tr '\n' ' ' | grep -q '@ @home @snapshots @snapshots/install @swap @var_cache @var_log'"
    check "read-only snapshot 'install'" sh -c "btrfs property get -ts '$R/.snapshots/install' ro | grep -qx ro=true"
    RU=$(blkid -s UUID -o value "$(findmnt -no SOURCE "$R" | sed 's/\[.*//')")
    check "fstab uses the real UUIDs" sh -c "grep -q '^UUID=$RU  /  btrfs  noatime,compress=zstd:1,subvol=@' '$R/etc/fstab' && grep -q '/boot  vfat' '$R/etc/fstab'"
    ESP=
    for _l in $(losetup -j "$T/disk.img" | cut -d: -f1); do
        [ "$(blkid -s TYPE -o value "$_l")" != vfat ] || ESP=$_l
    done
    export MTOOLS_SKIP_CHECK=1
    check "ESP is FAT32 with label QXD-ESP" test "$(blkid -s LABEL -o value "$ESP")" = QXD-ESP
    OFF=$(btrfs inspect-internal map-swapfile -r "$R/var/swap/swapfile")
    check "swap file for hibernation in /etc/fstab" grep -q '^/var/swap/swapfile  none  swap' "$R/etc/fstab"
    check "/tmp is a tmpfs of at most 25% of RAM" grep -qx 'tmpfs  /tmp  tmpfs  nosuid,nodev,mode=1777,size=25%  0 0' "$R/etc/fstab"
    check "boot menu in the ESP, with resume= at the swap file" sh -c "mtype -i '$ESP' ::/limine.conf | grep -q 'root=UUID=$RU rw rootflags=subvol=@ resume=UUID=$RU resume_offset=$OFF init=/qxd/gens/1/usr/lib/qxd/qxd-boot qxd.gen=1'"
    check "kernel in the ESP" mdir -b -i "$ESP" ::/qxd/7.3.2-qxd/vmlinuz
    check "UEFI fallback loader in the ESP" mdir -b -i "$ESP" ::/EFI/BOOT/BOOTX64.EFI
    check "user password set from the hash" grep -q "^tester:$HASH:" "$R/etc/shadow"
    check "root stays locked" grep -q '^root:!:' "$R/etc/shadow"
    check "hostname" test "$(cat "$R/etc/hostname")" = phobos
    check "install log kept in the system" test -s "$R/var/log/qxd-install.log"

    # qxd-genfstab (the manual installation) lists what the installer wrote.
    "$HERE/../qxd-genfstab" "$R" >"$T/genfstab" 2>"$T/out"
    noboot=; [ -z "${QI_ESP_MTOOLS:-}" ] || noboot=/boot # an ESP written by mtools is not mounted
    awk -v nb="$noboot" '!/^#/ && $2 != "none" && $2 != nb { print $1, $2, $3 }' "$R/etc/fstab" | sort >"$T/fstab.1"
    awk '!/^#/ { print $1, $2, $3 }' "$T/genfstab" | sort >"$T/fstab.2"
    diff "$T/fstab.1" "$T/fstab.2" >>"$T/out" 2>&1
    check "qxd-genfstab: the mounts of the installer's fstab, by UUID" cmp -s "$T/fstab.1" "$T/fstab.2"

    # qxd-chroot: a static program shows what it sees inside.
    cat >"$T/chk.c" <<'EOF'
#include <stdio.h>
#include <unistd.h>
int main(void)
{
    char b[4096];
    ssize_t n;
    FILE *f = fopen("/proc/self/mounts", "r");
    if (!f)
        return 2;
    while (fgets(b, sizeof b, f))
        fputs(b, stdout);
    n = readlink("/run/qxd/booted", b, sizeof b - 1);
    if (n < 0)
        return 3;
    b[n] = 0;
    printf("booted=%s\nusr=%s\n", b, access("/usr/bin/hello", X_OK) == 0 ? "yes" : "no");
    return 0;
}
EOF
    if "$ROVER_CC" -static -O2 -o "$R/qxd-chk" "$T/chk.c" >"$T/out" 2>&1; then
        "$HERE/../qxd-chroot" "$R" /qxd-chk >"$T/chroot.out" 2>&1
        st=$?
        cp "$T/chroot.out" "$T/out"
        check "qxd-chroot runs a command inside the new system" test "$st" = 0
        check "... with its own /proc, /sys, /dev, /dev/pts and /run" sh -c "for m in ' /proc proc ' ' /sys sysfs ' ' /dev devtmpfs ' ' /dev/pts devpts ' ' /run tmpfs '; do grep -q \"\$m\" '$T/chroot.out' || exit 1; done"
        check "... /run/qxd/booted is the current generation, so /usr resolves" sh -c "grep -qx 'booted=../../qxd/gens/1' '$T/chroot.out' && grep -qx 'usr=yes' '$T/chroot.out'"
        check "... and nothing stays mounted after it" sh -c "! grep -q ' $R/\(proc\|sys\|dev\|run\)' /proc/self/mounts"
        "$HERE/../qxd-chroot" "$R" /no-such-command >"$T/out" 2>&1
        check "... its exit status is the command's" test $? = 127
        rm -f "$R/qxd-chk"
    else
        echo "  skip  qxd-chroot (no static $ROVER_CC)"
    fi
    # The store of this system is the seed of the offline installation below
    # (on a live medium: the store of the live system).
    cp -a "$R/qxd/store" "$T/seed"
    umount -R "$R"
    for _l in $(losetup -j "$T/disk.img" | cut -d: -f1); do [ "$_l" = "$L" ] || losetup -d "$_l"; done

    sed 's/^profile = "tiny"/profile = "tiny"\n\n[packages]\ninstall = ["no-such-package"]/' "$T/plan.real" >"$T/plan.fail"
    SUM=$(head -c 16M "$T/disk.img" | sha256sum)
    "$QI" --plan "$T/plan.fail" --yes --profiles "$FX/qxd-profiles/profiles" >"$T/fail.out" 2>&1
    cp "$T/fail.out" "$T/out"
    check "unknown package: caught before the disk is touched" sh -c "grep -q 'nothing provides no-such-package' '$T/fail.out' && grep -q 'the disk was not touched' '$T/fail.out' && ! grep -q partitioning '$T/fail.out'"
    check "... the installed system is still there" test "$(head -c 16M "$T/disk.img" | sha256sum)" = "$SUM"

    QI_FAIL_AT=bootstrap "$QI" --plan "$T/plan.real" --yes --profiles "$FX/qxd-profiles/profiles" >"$T/fail.out" 2>&1
    cp "$T/fail.out" "$T/out"
    check "failure after partitioning says the disk was erased" has "$T/fail.out" "$L was already erased"
    check "... and undoes its mounts" sh -c "! mountpoint -q '$T/target'"
    check "... and its loop devices" test "$(losetup -j "$T/disk.img" | wc -l)" -eq 1

    # As from a live medium: its repository and the live store as the seed;
    # the packages directory is moved away, so not one package can be
    # downloaded. Base, ext4, only a root password.
    HASH_R=$(printf 'root\n' | openssl passwd -6 -stdin)
    cat >"$T/plan.medium" <<EOF
[install]
mode = "base"
source = "medium"
disk = "$L"
filesystem = "ext4"
esp_size_mib = 128

[system]
hostname = "deimos"

[desktop]
profile = "tiny"

[user]
root_password_hash = "$HASH_R"

[repo]
url = "https://mirror.example/qxd"
key = "$T/keys/test.pub"
EOF
    mv "$REPO/pkgs" "$REPO/pkgs.away"
    QI_KEEP_MOUNTED=1 QI_SEED=$T/seed QI_MEDIUM_REPO=file://$REPO \
        "$QI" --plan "$T/plan.medium" --yes --profiles "$FX/qxd-profiles/profiles" >"$T/medium.out" 2>&1
    mv "$REPO/pkgs.away" "$REPO/pkgs"
    cp "$T/medium.out" "$T/out"
    check "offline from the medium: installed without downloading a package" has "$T/medium.out" 'Qxd Linux is installed'
    check "... the program of the new generation runs" sh -c "LD_LIBRARY_PATH='$R/usr/lib' '$R/usr/bin/hello' Deimos | grep -qx 'Hello, Deimos, from libgreet 1.0'"
    check "... the system updates from the network mirror later" grep -qx 'url = \["https://mirror.example/qxd"\]' "$R/etc/qxd/system.toml"
    check "... root has the password, there is no other user" sh -c "grep -q '^root:$HASH_R:' '$R/etc/shadow' && ! grep -q '^tester:' '$R/etc/shadow'"
    RU=$(blkid -s UUID -o value "$(findmnt -no SOURCE "$R")")
    check "... ext4 root in fstab" grep -q "^UUID=$RU  /  ext4  " "$R/etc/fstab"
    umount -R "$R"
    for _l in $(losetup -j "$T/disk.img" | cut -d: -f1); do [ "$_l" = "$L" ] || losetup -d "$_l"; done
    losetup -d "$L"
fi

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
