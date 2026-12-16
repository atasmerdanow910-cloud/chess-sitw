# qxd-install: hardware probe. Everything that a beginner should never be
# asked: firmware type, CPU ISA level, AES-NI, RAM, GPU drivers, Wi-Fi/BT/
# sound firmware, microcode, laptop or not, disks.
# shellcheck shell=sh
#
# QI_SYS / QI_PROC / QI_DISKS let the tests feed a fake machine.

QI_SYS=${QI_SYS:-/sys}
QI_PROC=${QI_PROC:-/proc}

_cpu_flags() { awk -F: '/^flags/ { print " " $2 " "; exit }' "$QI_PROC/cpuinfo"; }

probe_firmware() { if [ -d "$QI_SYS/firmware/efi" ]; then echo uefi; else echo bios; fi; }

# x86-64-v3 = v2 (cx16 lahf popcnt sse4.1 sse4.2 ssse3) + avx avx2 bmi1 bmi2
# f16c fma lzcnt (shown as abm) movbe xsave.
probe_isa() {
    local _fl _f
    _fl=$(_cpu_flags)
    for _f in cx16 lahf_lm popcnt sse4_1 sse4_2 ssse3 avx avx2 bmi1 bmi2 f16c fma abm movbe xsave; do
        case $_fl in *" $_f "*) ;; *) echo x86-64; return 0 ;; esac
    done
    echo x86-64-v3
}

probe_aes() { case $(_cpu_flags) in *" aes "*) echo 1 ;; *) echo 0 ;; esac; }
probe_ram_mb() { awk '/^MemTotal:/ { printf "%d\n", $2 / 1024 }' "$QI_PROC/meminfo"; }
probe_cpu_vendor() {
    case $(awk -F': *' '/^vendor_id/ { print $2; exit }' "$QI_PROC/cpuinfo") in
    GenuineIntel) echo intel ;;
    AuthenticAMD) echo amd ;;
    *) echo none ;;
    esac
}

# PCI devices -> GPU drivers and firmware sets (names are tables of map.toml).
probe_pci() {
    local _d _class _ven _gpu _fw
    _gpu= _fw=
    for _d in "$QI_SYS"/bus/pci/devices/*; do
        [ -f "$_d/class" ] || continue
        _class=$(cat "$_d/class") _ven=$(cat "$_d/vendor")
        case $_class in
        0x03*)
            case $_ven in
            0x8086) _gpu="$_gpu intel" ;;
            0x1002) _gpu="$_gpu amd" ;;
            0x10de) _gpu="$_gpu nvidia" ;;
            0x1af4) _gpu="$_gpu virtio" ;;
            0x15ad) _gpu="$_gpu vmware" ;;
            *) _gpu="$_gpu generic" ;;
            esac ;;
        0x0280*)
            case $_ven in
            0x8086) _fw="$_fw intel-wifi" ;;
            0x10ec) _fw="$_fw realtek" ;;
            0x168c | 0x17cb) _fw="$_fw atheros" ;;
            0x14e4) _fw="$_fw broadcom" ;;
            0x14c3) _fw="$_fw mediatek" ;;
            esac ;;
        0x0401* | 0x0403*)
            # Intel audio DSPs (SOF) need firmware; plain HDA does not.
            [ "$_ven" != 0x8086 ] || [ "$_class" = 0x040300 ] || _fw="$_fw intel-sof" ;;
        esac
    done
    printf 'gpu=%s\nfw=%s\n' "$(printf '%s\n' $_gpu | awk 'NF && !s[$0]++' | tr '\n' ' ' | sed 's/ $//')" \
        "$(printf '%s\n' $_fw | awk 'NF && !s[$0]++' | tr '\n' ' ' | sed 's/ $//')"
}

probe_bluetooth() { if ls "$QI_SYS"/class/bluetooth/* >/dev/null 2>&1; then echo true; else echo false; fi; }
probe_laptop() { if ls -d "$QI_SYS"/class/power_supply/BAT* >/dev/null 2>&1; then echo true; else echo false; fi; }

# Disks to install on: "path size-bytes model" per line, without the live medium.
probe_disks() {
    if [ -n "${QI_DISKS:-}" ]; then printf '%s\n' "$QI_DISKS"; return 0; fi
    local _live
    _live=$(findmnt -no SOURCE /run/qxd/live/medium 2>/dev/null | xargs -r lsblk -no PKNAME 2>/dev/null | head -n 1)
    lsblk -dnbpo NAME,SIZE,TYPE,RO,MODEL 2>/dev/null | awk -v live="/dev/$_live" '
        $3 == "disk" && $4 == 0 && $1 != live && $1 !~ /\/(zram|loop)/ {
            m = ""; for (i = 5; i <= NF; i++) m = m (m == "" ? "" : " ") $i
            print $1, $2, (m == "" ? "-" : m) }'
}

probe_all() {
    echo "boot=$(probe_firmware)"
    echo "isa=$(probe_isa)"
    echo "aes=$(probe_aes)"
    echo "ram_mb=$(probe_ram_mb)"
    echo "microcode=$(probe_cpu_vendor)"
    probe_pci
    echo "bluetooth=$(probe_bluetooth)"
    echo "laptop=$(probe_laptop)"
}

# Human-readable size.
human_size() { awk -v b="$1" 'BEGIN { split("B KiB MiB GiB TiB", u); i = 1
    while (b >= 1024 && i < 5) { b /= 1024; i++ } printf (i > 3 ? "%.1f %s" : "%d %s"), b, u[i] }'; }
