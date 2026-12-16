# qxd-install: installation steps. Each step prints what it does, runs its
# commands through `run` (dry-run aware) and registers inverse actions.
# shellcheck shell=sh
#
# The disks are prepared here; everything inside the system (packages, /etc,
# users, services, boot menu) is created by `rover --root TARGET switch`: an
# installation is the first transaction of the new system, the same code path
# as every later update.

GPT_BIOS=21686148-6449-6E6F-744E-656564454649
GPT_ESP=C12A7328-F81F-11D2-BA4B-00A0C93EC93B
GPT_ROOT_X86_64=4F68BCE3-E8CD-4DB1-96E7-FBCAF984B709

# Path of partition N of DISK. In test mode (QI_LOOP_IMAGE) the kernel does
# not scan partitions of loop devices (containers), so each partition gets a
# loop device of its own at the right offset.
part_dev() {
    local _start _sectors _dev
    if [ -n "${QI_LOOP_IMAGE:-}" ] && [ -z "$QI_DRY" ]; then
        read -r _start _sectors <<EOF
$(partx -g -o START,SECTORS -n "$2" "$1")
EOF
        _dev=$(losetup -f --show -o $((_start * 512)) --sizelimit $((_sectors * 512)) "$QI_LOOP_IMAGE")
        echo "$_dev" >>"$QI_WORK/loops"
        on_rollback "losetup -d $_dev"
        echo "$_dev"
        return 0
    fi
    case $1 in *[0-9]) echo "${1}p$2" ;; *) echo "$1$2" ;; esac
}

uuid_of() {
    if [ -n "$QI_DRY" ]; then echo "<uuid:$1>"; else blkid -s UUID -o value "$1"; fi
}

mount_opts() { # extra options of the plan appended to the defaults $1
    local _o _x
    _o=$1
    for _x in $(plist install.mount_options); do
        case ",$_o," in *",$_x,"*) ;; *) _o="$_o,$_x" ;; esac
    done
    echo "$_o"
}

# erased WHAT: called right before the first destructive command. From then on
# a failure cannot give the old data back, and fail() says so (rover's own
# "nothing was changed" is about the new system only).
erased() {
    [ -n "$QI_DRY" ] || [ -s "$QI_WORK/erased" ] || printf '%s\n' "$1" >"$QI_WORK/erased"
}

step_partition() {
    DISK=$(pget install.disk)
    if [ "$(pget install.wipe true)" = true ]; then
        step partition "$(t "partitioning $DISK (GPT: BIOS boot, ESP, root)" "разметка $DISK (GPT: BIOS boot, ESP, корень)")"
        erased "$DISK"
        run wipefs -a "$DISK"
        printf 'label: gpt\nsize=1MiB, type=%s, name="bios"\nsize=%sMiB, type=%s, name="esp"\ntype=%s, name="qxd-root"\n' \
            "$GPT_BIOS" "$(pget install.esp_size_mib 1024)" "$GPT_ESP" "$GPT_ROOT_X86_64" >"$QI_WORK/sfdisk"
        run_sh "sfdisk -q --wipe always --wipe-partitions always '$DISK' <'$QI_WORK/sfdisk'"
        [ -n "$QI_DRY" ] || { udevadm settle 2>/dev/null || sleep 1; }
        ESP_NUM=2
        ESP_DEV=$(part_dev "$DISK" 2)
        ROOT_PART=$(part_dev "$DISK" 3)
        FORMAT_ESP=1
    else
        step partition "$(t "using existing partitions" "используются существующие разделы")"
        ROOT_PART=$(pget install.root_partition)
        ESP_DEV=$(pget install.esp_partition)
        ESP_NUM=$(printf '%s' "$ESP_DEV" | sed 's/.*[^0-9]//')
        FORMAT_ESP=; [ "$(pget install.format_esp false)" = false ] || FORMAT_ESP=1
    fi
}

step_luks() {
    local _c _ks
    ROOT_DEV=$ROOT_PART
    [ "$(pget install.encrypt false)" = true ] || return 0
    _c=$(pget install.cipher auto)
    if [ "$_c" = auto ]; then
        # Without AES-NI, Adiantum is several times faster than AES-XTS.
        if [ "$F_AES" = 1 ]; then _c=aes-xts-plain64; else _c=xchacha12,aes-adiantum-plain64; fi
    fi
    case $_c in aes-xts-plain64) _ks=512 ;; *) _ks=256 ;; esac
    step luks "$(t "encrypting $ROOT_PART (LUKS2, $_c, argon2id)" "шифрование $ROOT_PART (LUKS2, $_c, argon2id)")"
    erased "$ROOT_PART"
    run cryptsetup luksFormat --batch-mode --type luks2 --pbkdf argon2id --cipher "$_c" --key-size "$_ks" \
        --sector-size 4096 --label qxd-luks --key-file "${QI_LUKS_KEYFILE:-/dev/null}" "$ROOT_PART"
    run cryptsetup open --allow-discards --persistent --key-file "${QI_LUKS_KEYFILE:-/dev/null}" "$ROOT_PART" qxdroot
    on_rollback "cryptsetup close qxdroot"
    ROOT_DEV=/dev/mapper/qxdroot
    # A machine fact, like the UUIDs in /etc/fstab: rover turns it into
    # qxd.luks=qxdroot:UUID=... for the initramfs. system.toml stays portable.
    CRYPTTAB="qxdroot  UUID=$(uuid_of "$ROOT_PART")  none  luks,discard,x-initrd.attach"
}

step_filesystem() {
    local _sv
    FS=$(pget install.filesystem btrfs)
    step filesystem "$(t "creating file systems ($FS)" "создание файловых систем ($FS)")"
    erased "$ROOT_PART"
    [ -z "$FORMAT_ESP" ] || run mkfs.fat -F 32 -n QXD-ESP "$ESP_DEV"
    case $FS in
    btrfs)
        run mkfs.btrfs -q -f -L qxd-root "$ROOT_DEV"
        run mkdir -p "$QI_WORK/top"
        run mount -o noatime "$ROOT_DEV" "$QI_WORK/top"
        on_rollback "umount '$QI_WORK/top'"
        for _sv in @ @home @var_log @var_cache @snapshots; do
            run btrfs -q subvolume create "$QI_WORK/top/$_sv"
        done
        [ "$(pget install.swap zram)" != zram+file ] || run btrfs -q subvolume create "$QI_WORK/top/@swap"
        run umount "$QI_WORK/top" ;;
    ext4) run mkfs.ext4 -q -F -L qxd-root "$ROOT_DEV" ;;
    xfs) run mkfs.xfs -q -f -L qxd-root "$ROOT_DEV" ;;
    esac
}

# Btrfs layout: @ is /, the other subvolumes keep /home, logs, caches and
# snapshots out of the snapshots of /.
BTRFS_MOUNTS="@home:home @var_log:var/log @var_cache:var/cache @snapshots:.snapshots"

step_mount() {
    local _pair _sv _dir _mounts
    T=$QI_TARGET
    step mount "$(t "mounting the new system at $T" "монтирование новой системы в $T")"
    run mkdir -p "$T"
    case $FS in
    btrfs)
        ROOT_OPTS=$(mount_opts noatime,compress=zstd:1)
        run mount -o "$ROOT_OPTS,subvol=@" "$ROOT_DEV" "$T"
        on_rollback "umount -R '$T'"
        _mounts=$BTRFS_MOUNTS
        [ "$(pget install.swap zram)" != zram+file ] || _mounts="$_mounts @swap:var/swap"
        for _pair in $_mounts; do
            _sv=${_pair%%:*} _dir=${_pair#*:}
            run mkdir -p "$T/$_dir"
            run mount -o "$ROOT_OPTS,subvol=$_sv" "$ROOT_DEV" "$T/$_dir"
        done ;;
    *)
        ROOT_OPTS=$(mount_opts noatime)
        run mount -o "$ROOT_OPTS" "$ROOT_DEV" "$T"
        on_rollback "umount -R '$T'" ;;
    esac
    run mkdir -p "$T/boot"
    if [ -n "${QI_ESP_MTOOLS:-}" ]; then
        # Image builds on kernels without vfat (CI containers): the ESP is
        # staged in a tmpfs and written into the FAT file system with mtools
        # by step_finalize.
        info "$(t "the ESP is staged in memory and written with mtools at the end" \
                  "ESP собирается в памяти и записывается через mtools в конце")"
        run mount -t tmpfs -o mode=0700 qxd-esp "$T/boot"
    else
        run mount -o umask=0077 "$ESP_DEV" "$T/boot"
    fi
}

step_swapfile() {
    local _mib
    [ "$(pget install.swap zram)" = zram+file ] || return 0
    _mib=$(pget install.swapfile_mib 0)
    [ "$_mib" -gt 0 ] || _mib=$((F_RAM_MB + 1024))
    step swap "$(t "swap file of $_mib MiB for hibernation (zram stays the main swap)" \
                  "файл подкачки $_mib МиБ для гибернации (основная подкачка — zram)")"
    run mkdir -p "$T/var/swap"
    if [ "$FS" = btrfs ]; then
        run btrfs -q filesystem mkswapfile --size "${_mib}m" "$T/var/swap/swapfile"
    else
        run fallocate -l "${_mib}M" "$T/var/swap/swapfile"
        run chmod 600 "$T/var/swap/swapfile"
        run mkswap -q "$T/var/swap/swapfile"
    fi
    # resume= and resume_offset= are worked out by rover from /etc/fstab on
    # every boot menu update, so they stay right if the file is ever recreated.
}

step_fstab() {
    local _ru _eu _pair _sv _dir _mounts
    step fstab "$(t "writing /etc/fstab" "запись /etc/fstab")"
    _ru=$(uuid_of "$ROOT_DEV") _eu=$(uuid_of "$ESP_DEV")
    {
        echo "# Generated by qxd-install."
        echo "# <device>  <mount point>  <type>  <options>  <dump>  <pass>"
        case $FS in
        btrfs)
            echo "UUID=$_ru  /  btrfs  $ROOT_OPTS,subvol=@  0 0"
            _mounts=$BTRFS_MOUNTS
            [ "$(pget install.swap zram)" != zram+file ] || _mounts="$_mounts @swap:var/swap"
            for _pair in $_mounts; do
                _sv=${_pair%%:*} _dir=${_pair#*:}
                echo "UUID=$_ru  /$_dir  btrfs  $ROOT_OPTS,subvol=$_sv  0 0"
            done ;;
        ext4) echo "UUID=$_ru  /  ext4  $ROOT_OPTS  0 1" ;;
        xfs) echo "UUID=$_ru  /  xfs  $ROOT_OPTS  0 0" ;;
        esac
        echo "UUID=$_eu  /boot  vfat  umask=0077,noatime  0 2"
        echo "tmpfs  /tmp  tmpfs  nosuid,nodev,mode=1777,size=25%  0 0"
        [ "$(pget install.swap zram)" != zram+file ] || echo "/var/swap/swapfile  none  swap  defaults,pri=-2  0 0"
    } >"$QI_WORK/fstab"
    run mkdir -p "$T/etc"
    run install -m 644 "$QI_WORK/fstab" "$T/etc/fstab"
    if [ -n "${CRYPTTAB:-}" ]; then
        printf '# Generated by qxd-install.\n# <name>  <device>  <key file>  <options>\n%s\n' "$CRYPTTAB" >"$QI_WORK/crypttab"
        run install -m 600 "$QI_WORK/crypttab" "$T/etc/crypttab"
    fi
}

# Run a program of the new system inside it: qxd-chroot gives it fresh
# /proc, /sys, /dev and a /run with /run/qxd/booted (without which /usr of a
# Qxd system does not resolve), in a mount namespace of its own: nothing is
# left mounted afterwards, whatever happens inside.
in_target() { run "$QI_CHROOT" "$T" "$@"; }

# Where rover takes the packages from. "medium": the signed index on the live
# medium, packages copied from the live store (--seed), nothing downloaded;
# the installed system.toml still names the network mirror. "network": the
# mirror of the plan; the live store still saves every download it can.
rover_src() {
    if [ -n "$QI_SEED" ]; then printf '%s\n' --seed "$QI_SEED"; fi
    if [ "$(pget install.source network)" = medium ]; then printf '%s\n' --repo-url "$QI_MEDIUM_REPO"; fi
}

# Before the disk is touched: is the repository there, is its index signed by
# our key, does every package and service of system.toml resolve? rover
# switch --dry-run in a scratch root answers all of it (it fetches only the
# index and the qxd-profiles package), so a typo in "extra packages" or a dead
# mirror costs nothing.
step_preflight() {
    local _p _key _off
    _p=$QI_WORK/preflight _key=$(pget repo.key)
    step preflight "$(t "checking the repository and the package set" "проверка репозитория и набора пакетов")"
    [ -n "${QI_SYSTEM_TOML:-}" ] || plan_system_toml >"$QI_WORK/system.toml"
    _off=; [ "$(pget install.source network)" != medium ] || _off=--offline
    # shellcheck disable=SC2046
    set -- $(rover_src)
    if [ -n "$QI_DRY" ]; then
        run "$ROVER" --root "$_p" "$@" switch --dry-run $_off
        return 0
    fi
    mkdir -p "$_p/etc/qxd/keys"
    cp "$QI_WORK/system.toml" "$_p/etc/qxd/system.toml"
    cp "$_key" "$_p/etc/qxd/keys/${_key##*/}"
    if ! "$ROVER" --root "$_p" "$@" switch --dry-run $_off >"$QI_WORK/preflight.out" 2>&1; then
        cat "$QI_WORK/preflight.out" >>"$QI_LOG"
        grep -v 'nothing was changed' "$QI_WORK/preflight.out" >&2 || true
        fail "$(t "this system cannot be installed (see above); the disk was not touched" \
                  "эту систему нельзя установить (см. выше); диск не тронут")"
    fi
    cat "$QI_WORK/preflight.out" >>"$QI_LOG"
    info "$(sed -n 's/^==> //p' "$QI_WORK/preflight.out" | tr '\n' ' ')"
}

# The first rover transaction of the new system. Profiles come from the
# qxd-profiles package of the repository snapshot, like on every later switch.
step_bootstrap() {
    local _key
    _key=$(pget repo.key)
    step bootstrap "$(t "installing the system (rover switch)" "установка системы (rover switch)")"
    # A system.toml edited and checked in the Pro review wins over the plan.
    [ -n "${QI_SYSTEM_TOML:-}" ] || plan_system_toml >"$QI_WORK/system.toml"
    run mkdir -p "$T/etc/qxd/keys"
    run install -m 644 "$QI_WORK/system.toml" "$T/etc/qxd/system.toml"
    run install -m 644 "$_key" "$T/etc/qxd/keys/${_key##*/}"
    # shellcheck disable=SC2046
    set -- $(rover_src)
    if [ -n "$QI_DRY" ]; then
        run "$ROVER" --root "$T" "$@" switch
    else
        # rover's own progress goes to the terminal; its errors end the install.
        "$ROVER" --root "$T" "$@" switch 2>&1 | tee -a "$QI_LOG" >&2
        [ -d "$T/qxd/gens/1" ] || fail "$(t "rover could not install the system" "rover не смог установить систему")"
    fi
}

step_users() {
    local _u _h _r
    _u=$(pget user.name) _h=$(pget user.password_hash) _r=$(pget user.root_password_hash)
    step users "$(t "setting passwords" "установка паролей")"
    [ -n "$QI_DRY" ] && return 0
    [ -z "$_u" ] || grep -q "^$_u:" "$T/etc/shadow" || fail "$(t "rover did not create user $_u" "rover не создал пользователя $_u")"
    awk -F: -v OFS=: -v u="$_u" -v h="$_h" -v r="$_r" '
        $1 == u { $2 = h } $1 == "root" && r != "" { $2 = r } { print }' "$T/etc/shadow" >"$T/etc/shadow.new"
    chmod 600 "$T/etc/shadow.new"
    mv "$T/etc/shadow.new" "$T/etc/shadow"
}

step_bootloader() {
    local _fw
    _fw=$(pget install.firmware auto); [ "$_fw" != auto ] || _fw=$F_BOOT
    step bootloader "$(t "installing Limine ($_fw)" "установка Limine ($_fw)")"
    if [ "$(pget install.encrypt false)" = true ]; then
        # LUKS needs an initramfs (qxd-initrd) to ask for the passphrase; then
        # the boot menu is rebuilt to load it.
        in_target /usr/bin/qxd-initrd --all
        run "$ROVER" --root "$T" boot
    fi
    case $_fw in
    uefi)
        run install -D -m 644 "$T/usr/share/limine/BOOTX64.EFI" "$T/boot/EFI/BOOT/BOOTX64.EFI"
        if [ -d /sys/firmware/efi/efivars ] && have efibootmgr && [ -z "${QI_NO_NVRAM:-}" ]; then
            run efibootmgr -q --create --disk "$DISK" --part "$ESP_NUM" --label "Qxd Linux" --loader '\EFI\BOOT\BOOTX64.EFI'
        else
            info "$(t "no boot entry written to NVRAM: the firmware starts the fallback path EFI/BOOT/BOOTX64.EFI" \
                      "запись в NVRAM не создана: прошивка запустит резервный путь EFI/BOOT/BOOTX64.EFI")"
        fi ;;
    bios)
        run install -m 644 "$T/usr/share/limine/limine-bios.sys" "$T/boot/limine-bios.sys"
        run "$T/usr/bin/limine" bios-install "$DISK" ;;
    esac
    [ -n "$QI_DRY" ] || [ -f "$T/boot/limine.conf" ] ||
        fail "$(t "no boot menu: rover did not write /boot/limine.conf" "нет меню загрузки: rover не записал /boot/limine.conf")"
}

step_finalize() {
    local _l
    step finalize "$(t "finishing" "завершение")"
    if [ "$FS" = btrfs ]; then
        # The system as installed: the first restore point, in the boot menu.
        run btrfs -q subvolume snapshot -r "$T" "$T/.snapshots/install"
        run "$ROVER" --root "$T" boot
    fi
    [ -z "${QI_ESP_MTOOLS:-}" ] ||
        run_sh "cd '$T/boot' && MTOOLS_SKIP_CHECK=1 mcopy -s -o -m -i '$ESP_DEV' * ::/"
    [ -n "$QI_DRY" ] || { mkdir -p "$T/var/log"; cp "$QI_LOG" "$T/var/log/qxd-install.log"; chmod 600 "$T/var/log/qxd-install.log"; }
    run sync
    [ -n "${QI_KEEP_MOUNTED:-}" ] || unmount_target
}

# Take the new system down: unmount, close LUKS, detach the test loops.
unmount_target() {
    local _l
    run umount -R "$T"
    [ "$(pget install.encrypt false)" = false ] || run cryptsetup close qxdroot
    if [ -s "$QI_WORK/loops" ]; then
        while read -r _l; do losetup -d "$_l" 2>/dev/null || true; done <"$QI_WORK/loops"
    fi
    : >"$QI_WORK/rollback"
}

install_run() {
    step_preflight
    step_partition
    step_luks
    step_filesystem
    step_mount
    step_swapfile
    step_fstab
    step_bootstrap
    step_users
    step_bootloader
    step_finalize
}
