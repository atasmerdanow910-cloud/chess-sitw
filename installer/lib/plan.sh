# qxd-install: the installation plan (plan.toml) and the system.toml it yields.
# shellcheck shell=sh

# Load and validate a plan with rover's TOML parser and schema checker.
plan_load() {
    CFG_SCHEMA=$QI_SHARE/plan.schema config_load "$1"
    cp "$CFG_FLAT" "$QI_WORK/plan.flat"
    PLAN_FLAT=$QI_WORK/plan.flat
}
pget() { awk -F'\t' -v k="$1" '$1 == k && $2 != "arr" && $2 != "table" { print $3; f = 1; exit } END { exit !f }' "$PLAN_FLAT" || printf '%s\n' "${2:-}"; }
plist() { awk -F'\t' -v k="$1[]" '$1 == k { print $3 }' "$PLAN_FLAT"; }

# TOML basic string.
tq() { printf '"%s"' "$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g')"; }
# TOML array from the lines on stdin: no word splitting, no globbing (a "*"
# in a plan stays a "*" and is then refused by rover).
tarr() {
    local _a _x
    _a=
    while IFS= read -r _x; do
        [ -n "$_x" ] || continue
        _a="${_a:+$_a, }$(tq "$_x")"
    done
    printf '[%s]' "$_a"
}
# Free text from the UI ("git htop") as lines.
words() { printf '%s\n' "$*" | tr -s ' \t' '\n\n'; }

QI_NL='
'

# Semantic checks the schema cannot express. All problems are reported.
plan_check() {
    local _e _d _u _h _p
    _e=
    _d=$(pget install.disk)
    _u=$(pget user.name)
    _h=$(pget system.hostname)
    _p=$(pget desktop.profile none)
    if [ "$(pget install.wipe true)" = true ]; then
        [ -n "$_d" ] || _e="$_e$QI_NL  install.disk: $(t "required" "обязателен")"
        if [ -z "$QI_DRY" ] && [ -n "$_d" ]; then
            [ -b "$_d" ] || _e="$_e$QI_NL  install.disk: $(t "$_d is not a block device" "$_d не блочное устройство")"
            if [ -b "$_d" ] && lsblk -nro MOUNTPOINTS "$_d" 2>/dev/null | grep -q .; then
                _e="$_e$QI_NL  install.disk: $(t "$_d has mounted partitions" "на $_d смонтированы разделы")"
            fi
        fi
    else
        [ -n "$(pget install.root_partition)" ] ||
            _e="$_e$QI_NL  install.root_partition: $(t "required when wipe = false" "обязателен при wipe = false")"
        [ -n "$(pget install.esp_partition)" ] ||
            _e="$_e$QI_NL  install.esp_partition: $(t "required when wipe = false" "обязателен при wipe = false")"
    fi
    # A user, or (Base) only a root password: someone must be able to log in.
    if [ -n "$_u" ] || [ -z "$(pget user.root_password_hash)" ]; then
        printf '%s' "$_u" | grep -Eqx '[a-z_][a-z0-9_-]{0,30}' ||
            _e="$_e$QI_NL  user.name: $(t "lower-case latin letters, digits, - and _ (or only a root password)" "строчные латинские буквы, цифры, - и _ (или только пароль root)")"
        case $_u in root | bin | daemon | nobody) _e="$_e$QI_NL  user.name: $(t "reserved name" "зарезервированное имя")" ;; esac
    fi
    printf '%s' "$_h" | grep -Eqx '[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?' ||
        _e="$_e$QI_NL  system.hostname: $(t "letters, digits and -" "буквы, цифры и -")"
    # A crypt(3) hash goes into /etc/shadow as is: only its own alphabet is
    # allowed (a ":" or a newline would break the file).
    [ -z "$_u" ] || printf '%s' "$(pget user.password_hash)" | grep -Eqx '\$(6|5|y)\$[./0-9A-Za-z$=]+' ||
        _e="$_e$QI_NL  user.password_hash: $(t "a crypt(3) hash is required (openssl passwd -6)" "нужен хеш crypt(3) (openssl passwd -6)")"
    [ -z "$(pget user.root_password_hash)" ] ||
        printf '%s' "$(pget user.root_password_hash)" | grep -Eqx '\$(6|5|y)\$[./0-9A-Za-z$=]+' ||
        _e="$_e$QI_NL  user.root_password_hash: $(t "a crypt(3) hash is required (openssl passwd -6)" "нужен хеш crypt(3) (openssl passwd -6)")"
    if [ "$_p" != none ] && [ ! -f "$QI_PROFILES/$_p.toml" ]; then
        _e="$_e$QI_NL  desktop.profile: $(t "unknown profile $_p" "неизвестный профиль $_p")"
    fi
    if [ "$(pget install.encrypt false)" = true ] && [ -z "$QI_DRY" ] && [ ! -s "${QI_LUKS_KEYFILE:-}" ]; then
        _e="$_e$QI_NL  install.encrypt: $(t "no passphrase (QI_LUKS_KEYFILE)" "нет пароля шифрования (QI_LUKS_KEYFILE)")"
    fi
    if [ "$(pget install.source network)" = medium ] && [ -z "$QI_MEDIUM_OK" ] && [ -z "$QI_DRY" ]; then
        _e="$_e$QI_NL  install.source: $(t "\"medium\", but there is no repository at $QI_MEDIUM_REPO" \
                                          "\"medium\", но репозитория нет: $QI_MEDIUM_REPO")"
    fi
    [ -n "$(pget repo.url)" ] || _e="$_e$QI_NL  repo.url: $(t required обязателен)"
    if [ -z "$(pget repo.key)" ]; then
        _e="$_e$QI_NL  repo.key: $(t required обязателен)"
    elif [ ! -f "$(pget repo.key)" ] && [ -z "$QI_DRY" ]; then
        _e="$_e$QI_NL  repo.key: $(t "no such file" "нет такого файла") $(pget repo.key)"
    fi
    if [ -n "$_e" ]; then
        printf '%s%s\n' "$(t "the plan has errors:" "в плане ошибки:")" "$_e" >&2
        return 1
    fi
}

# The system.toml of the new system: choices of the plan + probed hardware.
plan_system_toml() {
    local _isa _fs _cmd _key _u _swap
    _isa=$(pget system.isa auto); [ "$_isa" != auto ] || _isa=$F_ISA
    _fs=$(pget install.filesystem btrfs)
    _key=$(pget repo.key)
    _u=$(pget user.name)
    _swap=$(pget install.swap zram)
    # shellcheck disable=SC2046
    _cmd=$(plist system.kernel_cmdline | tarr)
    [ "$_cmd" != "[]" ] || _cmd='["quiet", "loglevel=3"]'
    cat <<EOF
# Qxd Linux. Generated by qxd-install on $(date -u +%Y-%m-%d).
# This file IS your system: edit it, then run  rover switch
# (rover rollback goes back; rover gens lists the generations).

[system]
hostname = $(tq "$(pget system.hostname qxd)")
timezone = $(tq "$(pget system.timezone UTC)")
locale = $(tq "$(pget system.locale C.UTF-8)")
keymap = $(tq "$(pget system.keymap us)")
kernel = $(tq "$(pget system.kernel linux)")
kernel_cmdline = $_cmd
channel = $(tq "$(pget system.channel stable)")
isa = $(tq "$_isa")
generations_keep = 10

[boot]
loader = "limine"
timeout = 3
auto_rollback = true
esp = "/boot"

[storage]
filesystem = $(tq "$_fs")
snapshots = $([ "$_fs" = btrfs ] && echo true || echo false)
zram_size = $([ "$_swap" = none ] && echo '"0"' || echo '"50%"')
zram_algorithm = "zstd"

[hardware]                     # detected by qxd-install
gpu = $(words "$F_GPU" | tarr)
firmware = $(words "$F_FW" | tarr)
microcode = $(tq "$F_MICROCODE")
bluetooth = $F_BLUETOOTH
laptop = $F_LAPTOP

[desktop]
profile = $(tq "$(pget desktop.profile none)")
autologin = $([ "$(pget desktop.autologin false)" = true ] && [ -n "$_u" ] && tq "$_u" || echo '""')

[services]
enable = $(plist services.enable | tarr)
disable = $(plist services.disable | tarr)

[packages]
install = $(plist packages.install | tarr)
remove = []
$([ -z "$_u" ] || printf '\n[users.%s]\nfull_name = %s\ngroups = ["wheel", "audio", "video", "input"]\n' "$_u" "$(tq "$(pget user.full_name "$_u")")")

[repo]
url = [$(tq "$(pget repo.url)")]
keys = [$(tq "/etc/qxd/keys/${_key##*/}")]
EOF
}

# Write a plan from the answers collected by the TUI (variables A_*).
plan_write() {
    cat <<EOF
# Installation plan written by qxd-install ($A_MODE mode).
# Replay it unattended with:  qxd-install --plan plan.toml --yes

[install]
mode = $(tq "$A_MODE")
source = $(tq "${A_SOURCE:-network}")
disk = $(tq "$A_DISK")
wipe = true
firmware = "auto"
filesystem = $(tq "$A_FS")
encrypt = $A_ENCRYPT
cipher = "auto"
esp_size_mib = 1024
swap = $(tq "${A_SWAP:-zram}")
swapfile_mib = ${A_SWAPFILE_MIB:-0}

[system]
hostname = $(tq "$A_HOSTNAME")
timezone = $(tq "$A_TZ")
locale = $(tq "$A_LOCALE")
keymap = $(tq "$A_KEYMAP")
kernel = $(tq "${A_KERNEL:-linux}")
channel = $(tq "${A_CHANNEL:-stable}")
isa = $(tq "${A_ISA:-auto}")

[desktop]
profile = $(tq "$A_PROFILE")
autologin = ${A_AUTOLOGIN:-false}

[user]
name = $(tq "${A_USER:-}")
full_name = $(tq "${A_FULLNAME:-}")
password_hash = $(tq "${A_HASH:-}")
root_password_hash = $(tq "${A_ROOT_HASH:-}")

[packages]
install = $(words "${A_PACKAGES:-}" | tarr)

[services]
enable = $(words "${A_SERVICES:-}" | tarr)

[repo]
url = $(tq "$A_REPO_URL")
key = $(tq "$A_REPO_KEY")
EOF
}
