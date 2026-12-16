# qxd-install: text UI on top of dialog(1). The UI only collects answers and
# writes a plan; the installation itself is the same code as --plan.
# shellcheck shell=sh
#
# The start screen offers two ways, before anything else:
#   1 Ready system (mode "desktop"): disk, name, password. Desktop, packages
#     and language are those of the live session - the system you tried is
#     the system you get, copied from the live medium (no network needed).
#   2 Build it yourself (mode "base"): a menu like void-installer's. Items in
#     any order; Install puts a console base system (kernel, runit, network,
#     rover) on the disk and then offers a shell inside it (chroot) to add
#     exactly what is wanted: any desktop, window manager, driver, service.
#   3 By hand: prints the guide of the manual installation and exits.
# Both write the same plan.toml and are installed by the same steps.
# DIALOG=tests/fake-dialog replays recorded answers (tests).

DIALOG=${DIALOG:-dialog}
# The colours of the Qxd mark, unless the user has their own.
if [ -z "${DIALOGRC:-}" ] && [ -f "$QI_SHARE/dialogrc" ]; then
    DIALOGRC=$QI_SHARE/dialogrc
    export DIALOGRC
fi

# dlg ARGS... -> answer on stdout; status 1 = Back/Quit/Esc. Texts are laid
# out by hand (columns of the summaries): dialog must not collapse spaces.
dlg() {
    "$DIALOG" --backtitle "Qxd Linux - $(t installer установщик)" --no-collapse --ok-label "$(t OK Далее)" \
        --cancel-label "$(t Back Назад)" --yes-label "$(t Yes Да)" --no-label "$(t No Нет)" \
        --output-fd 3 "$@" 3>&1 1>&2
}

cancelled() { clear 2>/dev/null || true; say "$(t "installation cancelled, nothing was changed" "установка отменена, ничего не изменено")"; exit 1; }
msg() { dlg --title "$1" --msgbox "$2" 12 70 || true; }

# Strip control characters from free text answers.
clean() { printf '%s' "$1" | tr -d '\000-\037\177'; }

# Cyrillic to Latin, for the login proposed from a name (Алексей -> aleksey).
translit() { printf '%s' "$1" | LC_ALL=C sed -f "$QI_SHARE/translit.sed"; }

# "text<spaces>" to a width in characters, not bytes (menu columns in Cyrillic).
pad() {
    local _n
    _n=$(printf '%s' "$1" | LC_ALL=C.UTF-8 wc -m | tr -d ' ')
    printf '%s%*s' "$1" $(($2 > _n ? $2 - _n : 1)) ''
}

onoff() { if [ "$1" = true ]; then t on вкл; else t off выкл; fi; }

lang_set() {
    if [ "$1" = ru ]; then ROVER_RU=1 A_LOCALE=ru_RU.UTF-8 A_KEYMAP=ru A_TZ=Europe/Moscow
    else ROVER_RU= A_LOCALE=en_US.UTF-8 A_KEYMAP=us A_TZ=UTC; fi
}

# The live session: the booted generation keeps the system.toml it was built
# from (config.toml). Its profile and packages become the defaults of the
# ready system; its kind (desktop or console) picks the default way.
live_load() {
    local _f
    LIVE_PROFILE= LIVE_PACKAGES= LIVE_KIND=
    if [ -f "$QI_LIVE_CONFIG" ]; then
        _f=$QI_WORK/live.flat
        awk -v FNAME="$QI_LIVE_CONFIG" -f "$ROVER_LIB/toml.awk" "$QI_LIVE_CONFIG" >"$_f" 2>/dev/null || : >"$_f"
        LIVE_PROFILE=$(PLAN_FLAT=$_f pget desktop.profile "")
        LIVE_PACKAGES=$(PLAN_FLAT=$_f plist packages.install | grep -vx 'qxd-live' | tr '\n' ' ' | sed 's/ $//')
        if [ -f "$QI_PROFILES/$LIVE_PROFILE.toml" ]; then
            awk -v FNAME="$QI_PROFILES/$LIVE_PROFILE.toml" -f "$ROVER_LIB/toml.awk" "$QI_PROFILES/$LIVE_PROFILE.toml" >"$_f.p" 2>/dev/null || : >"$_f.p"
            LIVE_KIND=$(PLAN_FLAT=$_f.p pget profile.kind "")
        fi
    fi
    case $LIVE_KIND in console | base) QI_START_DEFAULT=2 ;; *) QI_START_DEFAULT=1 ;; esac
}

default_profile() { if [ "$F_RAM_MB" -lt 4096 ]; then echo xfce; else echo plasma; fi; }

# --- the start screen ------------------------------------------------------------
tui_start() {
    local _def
    _def=$QI_START_DEFAULT
    while :; do
        A_START=$(dlg --title "$(t "Qxd Linux: how do you want to install it?" "Qxd Linux: как установить систему?")" \
            --cancel-label "$(t Quit Выход)" --default-item "$_def" --menu \
            "$(t "Nothing is written to a disk before the last screen asks you." \
                 "До последнего экрана с подтверждением на диск ничего не пишется.")" 14 78 4 \
            1 "$(t "Ready system       disk, name, password - the rest is automatic" \
                   "Готовая система    диск, имя, пароль — остальное само")" \
            2 "$(t "Build it yourself  Base: a menu like void-installer, then chroot" \
                   "Собери сам         Base: меню как у void-installer, затем chroot")" \
            3 "$(t "By hand            the command line, step by step" \
                   "Вручную            командная строка, по шагам")" \
            L "$(t "Язык: русский" "Language: English")") || cancelled
        case $A_START in
        1) A_MODE=desktop; return 0 ;;
        2) A_MODE=base; return 0 ;;
        3) A_MODE=shell; return 0 ;;
        L) if [ -n "$ROVER_RU" ]; then lang_set en; else lang_set ru; fi; _def=L ;;
        esac
    done
}

# --- pieces shared by both ways --------------------------------------------------
tui_disk_pick() { # TITLE
    local _items _n
    _items=$(probe_disks | while read -r _d _s _m; do printf '%s\n%s\n' "$_d" "$(human_size "$_s")  $_m"; done)
    [ -n "$_items" ] || { msg "$1" "$(t "No disk to install on was found." "Не найден диск для установки.")"; return 1; }
    _n=$(printf '%s\n' "$_items" | awk 'END { print NR / 2 }')
    # shellcheck disable=SC2046
    A_DISK=$(IFS='
'; dlg --title "$1" --default-item "${A_DISK:-}" --menu "$(t "Install Qxd Linux on:" "Установить Qxd Linux на:")" 16 70 "$_n" $_items) || return 1
    A_DISK_SIZE=$(probe_disks | while read -r _d _s _m; do [ "$_d" != "$A_DISK" ] || human_size "$_s"; done)
}

# Ask a password twice; store it in variable $2. Status 1: Back.
tui_password() {
    local _a _b
    while :; do
        _a=$(dlg --title "$1" --insecure --passwordbox "$(t "Password:" "Пароль:")" 9 50) || return 1
        _b=$(dlg --title "$1" --insecure --passwordbox "$(t "Again:" "Ещё раз:")" 9 50) || return 1
        if [ -z "$_a" ]; then msg "$1" "$(t "The password is empty." "Пароль пустой.")"
        elif [ "$_a" != "$_b" ]; then msg "$1" "$(t "The passwords differ." "Пароли не совпадают.")"
        else eval "$2=\$_a"; return 0; fi
    done
}

# Name, login, password of the user. Status 1: Back.
tui_user() { # TITLE
    local _login _fn _u
    _fn=$(clean "$(dlg --title "$1" --inputbox "$(t "Your name:" "Ваше имя:")" 9 60 "${A_FULLNAME:-}")") || return 1
    _login=$(translit "$_fn" | awk '{ print tolower($1) }' | tr -cd 'a-z0-9_-')
    [ -n "$_login" ] || _login=user
    while :; do
        _u=$(clean "$(dlg --title "$1" --inputbox \
            "$(t "Login (latin letters, digits):" "Логин (латиница, цифры):")" 9 60 "$_login")") || return 1
        if printf '%s' "$_u" | grep -Eqx '[a-z_][a-z0-9_-]{0,30}'; then
            case $_u in root | bin | daemon | nobody) ;; *) break ;; esac
        fi
        msg "$(t Login Логин)" "$(t "Use lower-case latin letters and digits (not root)." "Используйте строчные латинские буквы и цифры (не root).")"
    done
    tui_password "$(t "Password of $_u" "Пароль для $_u")" A_PASS || return 1
    A_FULLNAME=$_fn A_USER=$_u
    A_HASH=$(printf '%s\n' "$A_PASS" | openssl passwd -6 -stdin)
    A_PASS=
}

# Disk encryption on or off; on asks for the passphrase.
tui_encrypt() {
    if [ "$A_ENCRYPT" = true ]; then
        A_ENCRYPT=false QI_LUKS_KEYFILE=; rm -f "$QI_WORK/luks.key"; return 0
    fi
    tui_password "$(t "Disk passphrase (asked at every boot)" "Пароль шифрования (вводится при каждой загрузке)")" A_LUKS_PASS || return 0
    (umask 077 && printf '%s' "$A_LUKS_PASS" >"$QI_WORK/luks.key")
    A_LUKS_PASS= QI_LUKS_KEYFILE=$QI_WORK/luks.key A_ENCRYPT=true
}

# Profiles of the live system as menu items, ordered for the machine:
# with less than 4 GiB of RAM the light ones come first. The tag names the
# profile, the item is its summary (kept under 60 characters: 80 columns).
profile_items() {
    local _f _flat _n _kind
    for _f in "$QI_PROFILES"/*.toml; do
        _n=${_f##*/}; _n=${_n%.toml}
        _flat=$QI_WORK/p.$_n.flat
        awk -v FNAME="$_f" -f "$ROVER_LIB/toml.awk" "$_f" >"$_flat" 2>/dev/null || continue
        _kind=$(PLAN_FLAT=$_flat pget profile.kind "")
        case $_kind in de | wm | console) ;; *) continue ;; esac
        printf '%s\t%s\t%s\t%s\n' "$(PLAN_FLAT=$_flat pget profile.weight medium)" "$(PLAN_FLAT=$_flat pget profile.order 50)" "$_n" \
            "$(PLAN_FLAT=$_flat pget "profile.$(t summary_en summary)" "")$([ "$(PLAN_FLAT=$_flat pget profile.status stable)" = stable ] || echo " [$(t experimental эксперимент.)]")"
    done | awk -F'\t' -v weak="$([ "$F_RAM_MB" -lt 4096 ] && echo 1)" '
        { w = ($1 == "light" ? 0 : $1 == "medium" ? 1 : 2); if (!weak) w = 0
          printf "%d\t%03d\t%s\t%s\n", w, $2, $3, $4 }' | sort -t "$(printf '\t')" -k1,1n -k2,2n | cut -f3,4
}

# Desktop environment or window manager (or the console).
tui_desktop() { # TITLE
    local _items _n _p
    _items=$(profile_items | tr '\t' '\n')
    _n=$(printf '%s\n' "$_items" | awk 'END { print NR / 2 }')
    # shellcheck disable=SC2046
    _p=$(IFS='
'; dlg --title "$1" --default-item "$A_PROFILE" --menu \
        "$(t "RAM: $F_RAM_MB MiB. Can be changed later in /etc/qxd/system.toml." \
             "ОЗУ: $F_RAM_MB МиБ. Сменить можно потом в /etc/qxd/system.toml.")" 22 78 14 $_items) || return 0
    A_PROFILE=$_p
}

# --- way 1: the ready system -----------------------------------------------------
desktop_summary() {
    local _src
    if [ "$A_SOURCE" = medium ]; then _src=$(t "from this medium, no network needed" "с этого носителя, сеть не нужна")
    else _src=$(t "from the network mirror" "из сетевого зеркала"); fi
    printf '%s\n\n' "$(t "Qxd Linux will be installed like this live session:" "Qxd Linux будет установлен таким же, как эта live-сессия:")"
    printf '  %s %s (%s): %s\n' "$(pad "$(t Disk Диск)" 13)" "$A_DISK" "${A_DISK_SIZE:-?}" \
        "$(t "the whole disk, Btrfs with snapshots" "весь диск, Btrfs со снимками")"
    printf '  %s %s%s\n' "$(pad "$(t Desktop "Рабочий стол")" 13)" "$A_PROFILE" "${A_PACKAGES:+ + $A_PACKAGES}"
    printf '  %s %s (%s), %s %s\n' "$(pad "$(t User Пользователь)" 13)" "$A_USER" "$A_FULLNAME" "$(t computer компьютер)" "$A_HOSTNAME"
    printf '  %s %s, %s %s, %s\n' "$(pad "$(t Language Язык)" 13)" "$A_LOCALE" "$(t keyboard клавиатура)" "$A_KEYMAP" "$A_TZ"
    printf '  %s %s\n' "$(pad "$(t Packages Пакеты)" 13)" "$_src"
}

tui_desktop_flow() {
    local _c
    A_MODE=desktop A_WIPE=true A_FS=btrfs A_ENCRYPT=false
    A_PROFILE=${LIVE_PROFILE:-$(default_profile)} A_PACKAGES=$LIVE_PACKAGES
    tui_disk_pick "$(t "1/3  Disk" "1/3  Диск")" || cancelled
    tui_user "$(t "2/3  You" "2/3  Пользователь")" || cancelled
    A_HOSTNAME=$A_USER-pc
    while :; do
        # No tags: the beginner sees only the words of the chosen language.
        _c=$(dlg --title "$(t "3/3  Ready" "3/3  Всё готово")" --cancel-label "$(t Quit Выход)" --default-item install --no-tags \
            --menu "$(desktop_summary)" 21 80 4 \
            install "$(t "Install now: ALL DATA ON $A_DISK WILL BE ERASED" "Установить: ВСЕ ДАННЫЕ НА $A_DISK БУДУТ СТЁРТЫ")" \
            encrypt "$(t "Disk encryption" "Шифрование диска"): $(onoff "$A_ENCRYPT")" \
            desktop "$(t "Another desktop" "Другой рабочий стол")" \
            disk "$(t "Another disk" "Другой диск")") || cancelled
        case $_c in
        install) return 0 ;;
        encrypt) tui_encrypt ;;
        desktop) tui_desktop "$(t Desktop "Рабочий стол")" ;;
        disk) tui_disk_pick "$(t Disk Диск)" || true ;;
        esac
    done
}

# --- way 2: build it yourself (Base) ---------------------------------------------
net_state() {
    if [ -n "${QI_TEST:-}" ]; then t offline "нет сети"
    elif ip route show default 2>/dev/null | grep -q .; then t online "есть"
    else t offline "нет сети"; fi
}
source_label() { if [ "$A_SOURCE" = medium ]; then t "medium, offline" "носитель, без сети"; else t network сеть; fi; }
disk_label() {
    if [ -z "${A_DISK:-}" ]; then echo -
    elif [ "$A_WIPE" = true ]; then echo "$A_DISK, $(t "whole disk" "весь диск")"
    else echo "$A_ROOT_PART + ESP $A_ESP_PART"; fi
}

tui_keymap() {
    A_KEYMAP=$(dlg --title "$(t Keyboard Клавиатура)" --default-item "$A_KEYMAP" --menu \
        "$(t "Keyboard layout (Latin is always available, Alt+Shift switches)" "Раскладка (латиница есть всегда, переключение Alt+Shift)")" 18 64 9 \
        us "English (US)" ru "Русская" ua "Українська" by "Беларуская" kz "Қазақша" \
        de "Deutsch" fr "Français" es "Español" pl "Polski") || true
}

tui_timezone() {
    local _z
    while :; do
        _z=$(clean "$(dlg --title "$(t "Time zone" "Часовой пояс")" --inputbox \
            "$(t "Region/City, e.g. Europe/Berlin" "Регион/Город, например Europe/Moscow")" 9 60 "$A_TZ")") || return 0
        if printf '%s' "$_z" | grep -Eqx '[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*' &&
            { [ ! -d /usr/share/zoneinfo ] || [ -f "/usr/share/zoneinfo/$_z" ] || [ -n "${QI_TEST:-}" ]; }; then
            A_TZ=$_z; return 0
        fi
        msg "$(t "Time zone" "Часовой пояс")" "$(t "Unknown time zone: $_z" "Неизвестный часовой пояс: $_z")"
    done
}

tui_locale() {
    A_LOCALE=$(dlg --title "$(t "Language of the system" "Язык системы")" --default-item "$A_LOCALE" --menu "" 16 60 8 \
        en_US.UTF-8 English ru_RU.UTF-8 "Русский" uk_UA.UTF-8 "Українська" be_BY.UTF-8 "Беларуская" \
        kk_KZ.UTF-8 "Қазақша" de_DE.UTF-8 Deutsch fr_FR.UTF-8 Français C.UTF-8 "C (POSIX)") || true
}

tui_hostname() {
    local _h
    while :; do
        _h=$(clean "$(dlg --title "$(t "Computer name" "Имя компьютера")" --inputbox "" 8 60 "$A_HOSTNAME")") || return 0
        printf '%s' "$_h" | grep -Eqx '[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?' && { A_HOSTNAME=$_h; return 0; }
        msg "$(t "Computer name" "Имя компьютера")" "$(t "Letters, digits and -" "Буквы, цифры и -")"
    done
}

tui_network() {
    if [ -n "${QI_TEST:-}" ]; then return 0; fi
    if have nmtui; then nmtui
    elif have iwctl; then clear; say "$(t "Wi-Fi: station wlan0 connect NAME; exit when done" "Wi-Fi: station wlan0 connect ИМЯ; exit — по окончании")"; iwctl
    else msg "$(t Network Сеть)" "$(ip -br address 2>/dev/null || t "no network tools" "нет сетевых утилит")"; fi
}

tui_source() {
    if [ -z "$QI_MEDIUM_OK" ]; then
        msg "$(t "Package source" "Источник пакетов")" "$(t "There is no repository on this medium: packages come from the network mirror." \
                                                           "На этом носителе нет репозитория: пакеты берутся из сетевого зеркала.")"
        return 0
    fi
    A_SOURCE=$(dlg --title "$(t "Package source" "Источник пакетов")" --default-item "$A_SOURCE" --menu "" 11 74 2 \
        medium "$(t "this medium: offline, the versions of the live session" "этот носитель: без сети, версии как в live-сессии")" \
        network "$(t "network mirror: the newest snapshot" "сетевое зеркало: самый свежий снимок")") || true
}

tui_root_password() {
    tui_password "$(t "Root password" "Пароль root")" A_ROOT_PASS || return 0
    A_ROOT_HASH=$(printf '%s\n' "$A_ROOT_PASS" | openssl passwd -6 -stdin)
    A_ROOT_PASS=
}

tui_user_account() {
    if [ -n "${A_USER:-}" ] && dlg --title "$(t User Пользователь)" --defaultno --yesno \
        "$(t "Remove user $A_USER from the plan?" "Убрать пользователя $A_USER из плана?")" 7 60; then
        A_USER= A_FULLNAME= A_HASH=; return 0
    fi
    tui_user "$(t "User (in group wheel: doas)" "Пользователь (группа wheel: doas)")" || true
}

tui_base_disk() {
    local _p1 _p2
    tui_disk_pick "$(t Disk Диск)" || return 0
    _p1=$(dlg --title "$(t Partitions Разделы)" --menu "" 11 74 2 \
        auto "$(t "Erase the whole disk: GPT, ESP + root (recommended)" "Стереть весь диск: GPT, ESP + корень (рекомендуется)")" \
        manual "$(t "My own partitions (cfdisk, then choose root and ESP)" "Свои разделы (cfdisk, затем выбрать корень и ESP)")") || return 0
    A_WIPE=true
    [ "$_p1" = manual ] || return 0
    [ -n "${QI_TEST:-}" ] || cfdisk "$A_DISK" || true
    _p2=$(lsblk -nrpo NAME,SIZE,FSTYPE "$A_DISK" 2>/dev/null | awk 'NR > 1 { print $1; print $2 " " $3 }')
    [ -n "$_p2" ] || _p2=$(printf '%s\n%s\n' "${A_DISK}2" "?" "${A_DISK}3" "?")
    # shellcheck disable=SC2046
    A_ROOT_PART=$(IFS='
'; dlg --title "$(t "Root partition (formatted)" "Корневой раздел (будет отформатирован)")" --menu "" 16 60 6 $_p2) || return 0
    # shellcheck disable=SC2046
    A_ESP_PART=$(IFS='
'; dlg --title "$(t "EFI system partition" "Системный раздел EFI")" --menu "" 16 60 6 $_p2) || return 0
    if dlg --title ESP --defaultno --yesno "$(t "Format the EFI partition? (No if other systems boot from it)" "Форматировать раздел EFI? (Нет, если с него грузятся другие системы)")" 8 64; then
        A_FORMAT_ESP=true
    else A_FORMAT_ESP=false; fi
    A_WIPE=false
}

tui_filesystem() {
    A_FS=$(dlg --title "$(t "File system" "Файловая система")" --default-item "$A_FS" --menu "" 13 74 3 \
        btrfs "$(t "Btrfs + snapshots (recommended)" "Btrfs + снимки (рекомендуется)")" \
        ext4 "$(t "ext4 - simple and fast" "ext4 - просто и быстро")" \
        xfs "$(t "XFS - large files" "XFS - большие файлы")") || return 0
    A_SWAP=$(dlg --title "$(t Swap Подкачка)" --default-item "$A_SWAP" --menu "" 12 74 3 \
        zram "$(t "zram only (fast, recommended)" "только zram (быстро, рекомендуется)")" \
        zram+file "$(t "zram + swap file (hibernation)" "zram + файл подкачки (гибернация)")" \
        none "$(t "none" "без подкачки")") || true
}

tui_kernel() {
    A_KERNEL=$(dlg --title "$(t Kernel Ядро)" --default-item "$A_KERNEL" --menu "" 11 70 2 \
        linux "$(t "latest stable (recommended)" "последнее стабильное (рекомендуется)")" \
        linux-lts "$(t "long-term support" "с долгосрочной поддержкой")") || return 0
    A_CHANNEL=$(dlg --title "$(t "Update channel" "Канал обновлений")" --default-item "$A_CHANNEL" --menu "" 12 74 3 \
        stable "$(t "stable: tested desktops, 72 h soak" "stable: проверенные окружения, выдержка 72 ч")" \
        testing "$(t "testing: passed package and boot tests" "testing: прошли тесты пакетов и загрузки")" \
        bleeding "$(t "bleeding: straight from the build farm" "bleeding: сразу со сборочной фермы")") || return 0
    A_ISA=$(dlg --title "$(t "Instruction set" "Набор инструкций")" --default-item "$A_ISA" --menu "$(t "Detected:" "Определено:") $F_ISA" 11 70 3 \
        auto "$(t "as detected" "как определено")" x86-64 "$(t "any 64-bit CPU" "любой 64-битный CPU")" \
        x86-64-v3 "AVX2 (Haswell+, Zen+)") || true
}

# Install is offered only when someone can log in and the disk is chosen.
base_ready() {
    local _m
    _m=
    [ -n "${A_DISK:-}" ] || _m="$_m$QI_NL - $(t "Disk: choose where to install" "Disk: выберите, куда устанавливать")"
    [ -n "${A_USER:-}" ] || [ -n "${A_ROOT_HASH:-}" ] ||
        _m="$_m$QI_NL - $(t "RootPassword or UserAccount: someone must be able to log in" "RootPassword или UserAccount: кто-то должен мочь войти")"
    [ -z "$_m" ] && return 0
    msg "$(t "Not yet" "Пока нельзя")" "$(t "Before Install:" "Перед установкой:")$_m"
    return 1
}

tui_base_menu() {
    local _sel _w
    A_MODE=base A_WIPE=true A_FS=btrfs A_ENCRYPT=false A_SWAP=zram A_PROFILE=minimal A_HOSTNAME=qxd
    A_KERNEL=linux A_CHANNEL=stable A_ISA=auto A_PACKAGES= A_SERVICES= A_USER= A_ROOT_HASH=
    _sel=Keyboard _w=27
    while :; do
        _sel=$(dlg --title "$(t "Qxd Base: build it yourself" "Qxd Base: собери сам")" --cancel-label "$(t Quit Выход)" \
            --default-item "$_sel" --menu "$(t "Any order; Enter changes an item. Install needs Disk and a login." \
                                                "В любом порядке; Enter — изменить пункт. Для Install нужны Disk и вход.")" 26 80 17 \
            Keyboard "$(pad "$(t "Keyboard layout" "Раскладка клавиатуры")" $_w)[$A_KEYMAP]" \
            Network "$(pad "$(t "Network (Wi-Fi, cable)" "Сеть (Wi-Fi, кабель)")" $_w)[$(net_state)]" \
            Source "$(pad "$(t "Package source" "Источник пакетов")" $_w)[$(source_label)]" \
            Hostname "$(pad "$(t "Computer name" "Имя компьютера")" $_w)[$A_HOSTNAME]" \
            Locale "$(pad "$(t "Language of the system" "Язык системы")" $_w)[$A_LOCALE]" \
            Timezone "$(pad "$(t "Time zone" "Часовой пояс")" $_w)[$A_TZ]" \
            RootPassword "$(pad "$(t "Root password" "Пароль root")" $_w)[$([ -n "$A_ROOT_HASH" ] && t set задан || t locked заблокирован)]" \
            UserAccount "$(pad "$(t "User (wheel, doas)" "Пользователь (wheel, doas)")" $_w)[${A_USER:--}]" \
            Disk "$(pad "$(t "Disk and partitions" "Диск и разделы")" $_w)[$(disk_label)]" \
            Filesystem "$(pad "$(t "File system, swap" "ФС, подкачка")" $_w)[$A_FS, $A_SWAP]" \
            Encryption "$(pad "$(t "Encryption (LUKS2)" "Шифрование (LUKS2)")" $_w)[$(onoff "$A_ENCRYPT")]" \
            Kernel "$(pad "$(t "Kernel, channel, ISA" "Ядро, канал, ISA")" $_w)[$A_KERNEL, $A_CHANNEL, $A_ISA]" \
            Desktop "$(pad "$(t "Desktop (optional)" "Рабочий стол (необяз.)")" $_w)[$A_PROFILE]" \
            Packages "$(pad "$(t "Extra packages" "Доп. пакеты")" $_w)[${A_PACKAGES:--}]" \
            Services "$(pad "$(t "Extra runit services" "Доп. сервисы runit")" $_w)[${A_SERVICES:--}]" \
            Install "$(t "Install the base system" "Установить базовую систему")" \
            Exit "$(t "Quit, nothing is changed" "Выйти, ничего не меняя")") || cancelled
        case $_sel in
        Keyboard) tui_keymap ;;
        Network) tui_network ;;
        Source) tui_source ;;
        Hostname) tui_hostname ;;
        Locale) tui_locale ;;
        Timezone) tui_timezone ;;
        RootPassword) tui_root_password ;;
        UserAccount) tui_user_account ;;
        Disk) tui_base_disk ;;
        Filesystem) tui_filesystem ;;
        Encryption) tui_encrypt ;;
        Kernel) tui_kernel ;;
        Desktop) tui_desktop "$(t "Desktop (optional)" "Рабочий стол (необязательно)")" ;;
        Packages) A_PACKAGES=$(clean "$(dlg --title "$(t Packages Пакеты)" --inputbox "$(t "Extra packages (space separated):" "Дополнительные пакеты (через пробел):")" 9 70 "$A_PACKAGES")") || true ;;
        Services) A_SERVICES=$(clean "$(dlg --title "$(t Services Сервисы)" --inputbox "$(t "Extra runit services, e.g. sshd chronyd:" "Дополнительные сервисы runit, например sshd chronyd:")" 9 70 "$A_SERVICES")") || true ;;
        Install) base_ready && return 0 ;;
        Exit) cancelled ;;
        esac
    done
}

# After a Base install the new system stays mounted: enter it, then finish.
tui_after_install() {
    local _c
    while :; do
        _c=$(dlg --title "$(t "The base system is installed" "Базовая система установлена")" --cancel-label "$(t Finish Завершить)" \
            --menu "$(t "It is mounted at $T. Enter it (Chroot) and add what you need:
  rover install sway foot      or    rover install plasma
  rover search WORD            to find packages
  nano /etc/qxd/system.toml    then  rover switch" \
                        "Она смонтирована в $T. Войдите (Chroot) и добавьте нужное:
  rover install sway foot      или    rover install plasma
  rover search СЛОВО           поиск пакетов
  nano /etc/qxd/system.toml    затем  rover switch")" 14 78 2 \
            Chroot "$(t "Enter the new system (shell, exit to come back)" "Войти в новую систему (оболочка, exit — назад)")" \
            Finish "$(t "Unmount and finish, then reboot" "Размонтировать и завершить, затем перезагрузка")") || _c=Finish
        case $_c in
        Chroot)
            clear 2>/dev/null || true
            if [ -n "$QI_DRY" ]; then run "$QI_CHROOT" "$T"
            else "$QI_CHROOT" "$T" || warn "$(t "the shell ended with an error" "оболочка завершилась с ошибкой")"; fi ;;
        Finish) return 0 ;;
        esac
    done
}

# Pro-style review before a Base install: the system.toml, editable.
tui_review() {
    plan_load "$QI_WORK/plan.toml"
    plan_system_toml >"$QI_WORK/system.toml"
    if dlg --title system.toml --defaultno --yesno \
        "$(t "Edit system.toml before installing?" "Отредактировать system.toml перед установкой?")" 7 60; then
        while :; do
            ${EDITOR:-vi} "$QI_WORK/system.toml"
            "$ROVER" --config "$QI_WORK/system.toml" --profiles "$QI_PROFILES" check >"$QI_WORK/check" 2>&1 && break
            dlg --title "rover check" --textbox "$QI_WORK/check" 20 76 || true
        done
        QI_SYSTEM_TOML=$QI_WORK/system.toml
    fi
    if [ "$A_WIPE" = true ]; then
        dlg --title "$(t "Ready" "Всё готово")" --defaultno --yesno \
            "$(t "ALL DATA ON $A_DISK WILL BE ERASED. Install the base system now?" "ВСЕ ДАННЫЕ НА $A_DISK БУДУТ СТЁРТЫ. Установить базовую систему?")" 8 70 || cancelled
    else
        dlg --title "$(t "Ready" "Всё готово")" --defaultno --yesno \
            "$(t "$A_ROOT_PART will be formatted. Install the base system now?" "$A_ROOT_PART будет отформатирован. Установить базовую систему?")" 8 70 || cancelled
    fi
}

tui_main() {
    live_load
    case ${QI_START:-} in
    desktop) A_MODE=desktop ;;
    base) A_MODE=base ;;
    *) tui_start ;;
    esac
    A_SOURCE=network
    [ -z "$QI_MEDIUM_OK" ] || A_SOURCE=medium
    case $A_MODE in
    shell)
        # Linux consoles keep no scrollback: a pager, so the top is not lost.
        clear 2>/dev/null || true
        if [ -t 1 ] && have less; then
            qi_guide | less -Ps"$(t "arrows scroll, q quits" "стрелки — листать, q — выйти")"
        else qi_guide; fi
        say "$(t "The guide again: qxd-install --guide | less   (Alt+F2: a second console)" \
                 "Инструкция снова: qxd-install --guide | less   (Alt+F2 — второй терминал)")"
        exit 0 ;;
    desktop) tui_desktop_flow ;;
    base) tui_base_menu ;;
    esac
    A_REPO_URL=$QI_REPO_URL A_REPO_KEY=$QI_REPO_KEY
    plan_write >"$QI_WORK/plan.toml"
    if [ "$A_WIPE" = false ]; then
        sed -i "s|^wipe = true$|wipe = false\nroot_partition = $(tq "$A_ROOT_PART")\nesp_partition = $(tq "$A_ESP_PART")\nformat_esp = $A_FORMAT_ESP|" "$QI_WORK/plan.toml"
    fi
    [ "$A_MODE" != base ] || tui_review
}
