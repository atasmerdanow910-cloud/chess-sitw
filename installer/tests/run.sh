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
"$QI" --plan "$EX/beginner.toml" --dry-run --print-system >"$T/sys1" 2>&1
check "system.toml: detected hardware" sh -c "grep -qx 'gpu = \[\"intel\"\]' '$T/sys1' && grep -qx 'firmware = \[\"intel-wifi\", \"intel-sof\"\]' '$T/sys1' && grep -qx 'laptop = true' '$T/sys1'"
check "system.toml: ISA and profile" sh -c "grep -qx 'isa = \"x86-64-v3\"' '$T/sys1' && grep -qx 'profile = \"plasma\"' '$T/sys1'"
check "system.toml passes rover check" "$ROVER" --config "$T/sys1" --profiles "$HERE/../../profiles" check
"$QI" --plan "$EX/pro-luks-ext4.toml" --dry-run --print-system >"$T/sys2" 2>&1
check "pro: kernel, channel, services, packages" sh -c "grep -qx 'kernel = \"linux-lts\"' '$T/sys2' && grep -qx 'channel = \"testing\"' '$T/sys2' && grep -qx 'enable = \[\"sshd\", \"chronyd\"\]' '$T/sys2' && grep -qx 'install = \[\"git\", \"neovim\", \"htop\"\]' '$T/sys2'"
"$QI" --plan "$EX/pro-luks-ext4.toml" --dry-run >"$T/dry2" 2>&1
check "pro dry run: AES-XTS with AES-NI" has "$T/dry2" 'luksFormat .*--cipher aes-xts-plain64 --key-size 512'
check "pro dry run: swap file, mount options" sh -c "grep -q 'fallocate -l 8192M' '$T/dry2' && grep -q 'mount -o noatime,commit=60 /dev/mapper/qxdroot' '$T/dry2'"
check "dry run changes nothing" has "$T/dry2" 'dry run finished'
QI_SYS=$T/old/sys QI_PROC=$T/old/proc "$QI" --plan "$EX/pro-luks-ext4.toml" --dry-run >"$T/dry3" 2>&1
check "no AES-NI: Adiantum" has "$T/dry3" '--cipher xchacha12,aes-adiantum-plain64 --key-size 256'
check "BIOS machine: limine bios-install" has "$T/dry3" 'limine bios-install /dev/sda'
"$QI" --plan "$EX/beginner.toml" --dry-run >"$T/dry1" 2>&1
check "beginner dry run: btrfs subvolumes" sh -c "grep -c 'btrfs -q subvolume create' '$T/dry1' | grep -qx 5"
check "beginner dry run: ESP and root partitions" sh -c "grep -q 'mkfs.fat -F 32 -n QXD-ESP /dev/nvme0n1p2' '$T/dry1' && grep -q 'mkfs.btrfs -q -f -L qxd-root /dev/nvme0n1p3' '$T/dry1'"

bad_plan() { sed "$1" "$EX/beginner.toml" >"$T/bad.toml"; }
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

section "text UI (replayed answers)"
cat >"$T/answers.beginner" <<'EOF'
ru
beginner
ru
Europe/Moscow
/dev/vda
btrfs
no
xfce
Алексей Тест
alex
secret1
secret2
secret
secret
mars
yes
EOF
FAKE_DIALOG_ANSWERS=$T/answers.beginner FAKE_DIALOG_LOG=$T/dialog.log \
    "$QI" --dry-run --save-plan "$T/plan.beginner" >"$T/tui1" 2>&1
check "beginner flow completes (dry run)" has "$T/tui1" 'пробный прогон завершён'
check "four numbered screens" sh -c "for s in 1/4 2/4 3/4 4/4; do grep -q \"\$s\" '$T/dialog.log' || exit 1; done"
check "password mismatch is caught" sh -c "grep -c '^msgbox' '$T/dialog.log' | grep -qx 1"
check "weak machine (3 GiB): light desktops first" sh -c "grep '3/4' '$T/dialog.log' | cut -f3 | grep -q '^xfce lxqt mate .* plasma gnome$'"
check "plan: disk, fs, desktop, keymap" sh -c "grep -qx 'disk = \"/dev/vda\"' '$T/plan.beginner' && grep -qx 'filesystem = \"btrfs\"' '$T/plan.beginner' && grep -qx 'profile = \"xfce\"' '$T/plan.beginner' && grep -qx 'keymap = \"ru\"' '$T/plan.beginner'"
H=$(sed -n 's/^password_hash = "\(.*\)"$/\1/p' "$T/plan.beginner")
S=$(printf '%s' "$H" | cut -d'$' -f3)
check "plan: password stored only as a SHA-512 crypt hash" test "$(printf 'secret\n' | openssl passwd -6 -salt "$S" -stdin)" = "$H"
check "plan: no plain password" sh -c "! grep -q 'secret' '$T/plan.beginner'"
check "plan: release key of the live medium" grep -qx 'key = "/usr/share/qxd/keys/qxd.pub"' "$T/plan.beginner"
check "saved plan replays" "$QI" --plan "$T/plan.beginner" --dry-run

cat >"$T/answers.pro" <<'EOF'
en
pro
us
UTC
/dev/vda
manual
/dev/vda3
/dev/vda1
no
ext4
yes
diskpass
diskpass
sway
Dev Eloper
dev
pw
pw
devbox
linux-lts
bleeding
x86-64
zram+file
git htop
sshd
no
no
yes
EOF
rm -f "$T/dialog.log" "$T/dialog.log.n"
FAKE_DIALOG_ANSWERS=$T/answers.pro FAKE_DIALOG_LOG=$T/dialog.log \
    "$QI" --dry-run --save-plan "$T/plan.pro" >"$T/tui2" 2>&1
check "pro flow completes (dry run)" has "$T/tui2" 'dry run finished'
check "pro plan: existing partitions" sh -c "grep -qx 'wipe = false' '$T/plan.pro' && grep -qx 'root_partition = \"/dev/vda3\"' '$T/plan.pro' && grep -qx 'format_esp = false' '$T/plan.pro'"
check "pro plan: kernel, channel, ISA, swap" sh -c "grep -qx 'kernel = \"linux-lts\"' '$T/plan.pro' && grep -qx 'channel = \"bleeding\"' '$T/plan.pro' && grep -qx 'isa = \"x86-64\"' '$T/plan.pro' && grep -qx 'swap = \"zram+file\"' '$T/plan.pro'"
check "pro: existing ESP is kept" sh -c "! grep -q 'mkfs.fat' '$T/tui2'"
check "pro: encryption with the entered passphrase file" has "$T/tui2" 'luksFormat .*--key-file .*/luks.key /dev/vda3'
printf 'ru\nbeginner\nru\nEurope/Moscow\n<cancel>\n' >"$T/answers.cancel"
rm -f "$T/dialog.log" "$T/dialog.log.n"
FAKE_DIALOG_ANSWERS=$T/answers.cancel FAKE_DIALOG_LOG=$T/dialog.log "$QI" >"$T/out.c" 2>&1
check "cancel leaves everything untouched" sh -c "grep -q 'ничего не изменено' '$T/out.c'"

section "text UI with the real dialog(1) in a terminal"
PY=${TEST_PYTHON:-python3}
if command -v dialog >/dev/null && "$PY" -c 'import pyte' 2>/dev/null; then
    DIALOG=dialog "$PY" "$HERE/tui-pty.py" "$QI" --dry-run >"$T/pty.out" 2>&1
    cp "$T/pty.out" "$T/out"
    check "15 screens typed like a person, dry run finished" sh -c "grep -q '^== exit status 0' '$T/pty.out' && grep -c '^   screen' '$T/pty.out' | grep -qx 15 && grep -q 'dry run finished' '$T/pty.out'"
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
mode = "beginner"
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
    check "boot menu in the ESP, with resume= at the swap file" sh -c "mtype -i '$ESP' ::/limine.conf | grep -q 'root=UUID=$RU rw rootflags=subvol=@ resume=UUID=$RU resume_offset=$OFF init=/qxd/gens/1/usr/lib/qxd/qxd-boot qxd.gen=1'"
    check "kernel in the ESP" mdir -b -i "$ESP" ::/qxd/7.3.2-qxd/vmlinuz
    check "UEFI fallback loader in the ESP" mdir -b -i "$ESP" ::/EFI/BOOT/BOOTX64.EFI
    check "user password set from the hash" grep -q "^tester:$HASH:" "$R/etc/shadow"
    check "root stays locked" grep -q '^root:!:' "$R/etc/shadow"
    check "hostname" test "$(cat "$R/etc/hostname")" = phobos
    check "install log kept in the system" test -s "$R/var/log/qxd-install.log"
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
    losetup -d "$L"
fi

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
