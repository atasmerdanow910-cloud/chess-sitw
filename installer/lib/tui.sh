# qxd-install: text UI on top of dialog(1). The UI only collects answers and
# writes a plan; the installation itself is the same code as --plan.
# shellcheck shell=sh
#
# Beginner: 1 language+keyboard, 2 disk, 3 desktop, 4 user. Everything else
# is detected. Pro adds kernel, channel, ISA, manual partitions, swap, LUKS
# cipher, packages, services and editing system.toml before installing.
# DIALOG=tests/fake-dialog replays recorded answers (tests).

DIALOG=${DIALOG:-dialog}

# dlg ARGS... -> answer on stdout; status 1 = cancel.
dlg() { "$DIALOG" --backtitle "Qxd Linux - $(t installer установщик)" --output-fd 3 "$@" 3>&1 1>&2; }

cancelled() { clear 2>/dev/null || true; say "$(t "installation cancelled, nothing was changed" "установка отменена, ничего не изменено")"; exit 1; }
msg() { dlg --title "$1" --msgbox "$2" 10 64 || true; }

# Strip control characters from free text answers.
clean() { printf '%s' "$1" | tr -d '\000-\037\177'; }

tui_language() {
    A_LANG=$(dlg --title "Language / Язык" --menu "" 10 40 2 ru "Русский" en "English") || cancelled
    if [ "$A_LANG" = ru ]; then
        ROVER_RU=1 A_LOCALE=ru_RU.UTF-8 A_KEYMAP=ru A_TZ=Europe/Moscow
    else
        ROVER_RU= A_LOCALE=en_US.UTF-8 A_KEYMAP=us A_TZ=UTC
    fi
    A_MODE=$(dlg --title "$(t "Installation mode" "Режим установки")" --menu "" 11 70 2 \
        beginner "$(t "Beginner - 4 screens, everything else automatic" "Новичок - 4 экрана, остальное автоматически")" \
        pro "$(t "Pro - partitions, encryption, kernel, services" "Профи - разделы, шифрование, ядро, сервисы")") || cancelled
}

# Screen 1: keyboard and time zone (proposed from the language).
tui_keyboard() {
    A_KEYMAP=$(dlg --title "$(t "1/4  Keyboard" "1/4  Клавиатура")" --default-item "$A_KEYMAP" --menu \
        "$(t "Keyboard layout (Latin is always available, Alt+Shift switches)" "Раскладка (латиница есть всегда, переключение Alt+Shift)")" 18 64 9 \
        us "English (US)" ru "Русская" ua "Українська" by "Беларуская" kz "Қазақша" \
        de "Deutsch" fr "Français" es "Español" pl "Polski") || cancelled
    while :; do
        A_TZ=$(clean "$(dlg --title "$(t "1/4  Time zone" "1/4  Часовой пояс")" --inputbox \
            "$(t "Region/City, e.g. Europe/Berlin" "Регион/Город, например Europe/Moscow")" 9 60 "$A_TZ")") || cancelled
        if printf '%s' "$A_TZ" | grep -Eqx '[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*'; then
            [ ! -d /usr/share/zoneinfo ] || [ -f "/usr/share/zoneinfo/$A_TZ" ] || [ -n "${QI_TEST:-}" ] && break
        fi
        msg "$(t "Time zone" "Часовой пояс")" "$(t "Unknown time zone: $A_TZ" "Неизвестный часовой пояс: $A_TZ")"
    done
}

# Screen 2: disk, file system, encryption.
tui_disk() {
    local _items _n _p1 _p2
    _items=$(probe_disks | while read -r _d _s _m; do printf '%s\n%s\n' "$_d" "$(human_size "$_s")  $_m"; done)
    [ -n "$_items" ] || { msg "$(t Disk Диск)" "$(t "No disk to install on was found." "Не найден диск для установки.")"; cancelled; }
    _n=$(printf '%s\n' "$_items" | awk 'END { print NR / 2 }')
    # shellcheck disable=SC2046
    A_DISK=$(IFS='
'; dlg --title "$(t "2/4  Disk" "2/4  Диск")" --menu "$(t "Install Qxd Linux on:" "Установить Qxd Linux на:")" 16 70 "$_n" $_items) || cancelled
    A_WIPE=true
    if [ "$A_MODE" = pro ]; then
        _p1=$(dlg --title "$(t Partitions Разделы)" --menu "" 11 70 2 \
            auto "$(t "Erase the whole disk (GPT, recommended)" "Стереть весь диск (GPT, рекомендуется)")" \
            manual "$(t "Use existing partitions (cfdisk first)" "Использовать существующие разделы (сначала cfdisk)")") || cancelled
        if [ "$_p1" = manual ]; then
            A_WIPE=false
            [ -n "${QI_TEST:-}" ] || cfdisk "$A_DISK" || true
            _p2=$(lsblk -nrpo NAME,SIZE,FSTYPE "$A_DISK" 2>/dev/null | awk 'NR > 1 { print $1; print $2 " " $3 }')
            [ -n "$_p2" ] || _p2=$(printf '%s\n%s\n' "${A_DISK}2" "?" "${A_DISK}3" "?")
            A_ROOT_PART=$(IFS='
'; dlg --title "$(t "Root partition" "Корневой раздел")" --menu "" 16 60 6 $_p2) || cancelled
            A_ESP_PART=$(IFS='
'; dlg --title "$(t "EFI system partition" "Системный раздел EFI")" --menu "" 16 60 6 $_p2) || cancelled
            if dlg --title ESP --defaultno --yesno "$(t "Format the EFI partition? (No if other systems boot from it)" "Форматировать раздел EFI? (Нет, если с него грузятся другие системы)")" 8 64; then
                A_FORMAT_ESP=true
            else A_FORMAT_ESP=false; fi
        fi
    fi
    A_FS=$(dlg --title "$(t "2/4  File system" "2/4  Файловая система")" --default-item btrfs --menu "" 13 74 3 \
        btrfs "$(t "Btrfs + snapshots (recommended)" "Btrfs + снимки (рекомендуется)")" \
        ext4 "$(t "ext4 - simple and fast" "ext4 - просто и быстро")" \
        xfs "$(t "XFS - large files" "XFS - большие файлы")") || cancelled
    A_ENCRYPT=false
    if dlg --title "$(t Encryption Шифрование)" --defaultno --yesno \
        "$(t "Encrypt the disk? You will type a passphrase at every boot." "Зашифровать диск? Пароль нужно будет вводить при каждой загрузке.")" 8 64; then
        A_ENCRYPT=true
        tui_password "$(t "Disk passphrase" "Пароль шифрования")" A_LUKS_PASS
        (umask 077 && printf '%s' "$A_LUKS_PASS" >"$QI_WORK/luks.key")
        QI_LUKS_KEYFILE=$QI_WORK/luks.key
        A_LUKS_PASS=
    fi
}

# Ask a password twice; store it in variable $2.
tui_password() {
    local _a _b
    while :; do
        _a=$(dlg --title "$1" --insecure --passwordbox "$(t "Password:" "Пароль:")" 9 50) || cancelled
        _b=$(dlg --title "$1" --insecure --passwordbox "$(t "Again:" "Ещё раз:")" 9 50) || cancelled
        if [ -z "$_a" ]; then msg "$1" "$(t "The password is empty." "Пароль пустой.")"
        elif [ "$_a" != "$_b" ]; then msg "$1" "$(t "The passwords differ." "Пароли не совпадают.")"
        else eval "$2=\$_a"; return 0; fi
    done
}

# Profiles of the live system as menu items, ordered for the machine:
# with less than 4 GiB of RAM the light ones come first.
profile_items() {
    local _f _flat _n _kind
    for _f in "$QI_PROFILES"/*.toml; do
        _n=${_f##*/}; _n=${_n%.toml}
        _flat=$QI_WORK/p.$_n.flat
        awk -v FNAME="$_f" -f "$ROVER_LIB/toml.awk" "$_f" >"$_flat" 2>/dev/null || continue
        _kind=$(PLAN_FLAT=$_flat pget profile.kind "")
        case $_kind in de | wm | console) ;; *) continue ;; esac
        printf '%s\t%s\t%s\t%s\t%s\n' "$(PLAN_FLAT=$_flat pget profile.weight medium)" "$(PLAN_FLAT=$_flat pget profile.order 50)" \
            "$_n" "$(PLAN_FLAT=$_flat pget profile.title "$_n")" \
            "$(PLAN_FLAT=$_flat pget "profile.$(t summary_en summary)" "")$([ "$(PLAN_FLAT=$_flat pget profile.status stable)" = stable ] || echo " [$(t experimental эксперимент.)]")"
    done | awk -F'\t' -v weak="$([ "$F_RAM_MB" -lt 4096 ] && echo 1)" '
        { w = ($1 == "light" ? 0 : $1 == "medium" ? 1 : 2); if (!weak) w = 0
          printf "%d\t%03d\t%s\t%s - %s\n", w, $2, $3, $4, $5 }' | sort -t "$(printf '\t')" -k1,1n -k2,2n | cut -f3,4
}

# Screen 3: desktop environment or window manager.
tui_desktop() {
    local _items _n _def
    _items=$(profile_items | tr '\t' '\n')
    _n=$(printf '%s\n' "$_items" | awk 'END { print NR / 2 }')
    if [ "$F_RAM_MB" -lt 4096 ]; then _def=xfce; else _def=plasma; fi
    # shellcheck disable=SC2046
    A_PROFILE=$(IFS='
'; dlg --title "$(t "3/4  Desktop" "3/4  Рабочий стол")" --default-item "$_def" --menu \
        "$(t "RAM: $F_RAM_MB MiB. All of them can be added or changed later in /etc/qxd/system.toml." \
             "ОЗУ: $F_RAM_MB МиБ. Сменить или добавить можно потом в /etc/qxd/system.toml.")" 22 78 14 $_items) || cancelled
}

# Screen 4: the user.
tui_user() {
    local _login
    A_FULLNAME=$(clean "$(dlg --title "$(t "4/4  User" "4/4  Пользователь")" --inputbox "$(t "Your name:" "Ваше имя:")" 9 60)") || cancelled
    _login=$(printf '%s' "$A_FULLNAME" | awk '{ print tolower($1) }' | tr -cd 'a-z0-9_-')
    [ -n "$_login" ] || _login=user
    while :; do
        A_USER=$(clean "$(dlg --title "$(t "4/4  User" "4/4  Пользователь")" --inputbox \
            "$(t "Login (latin letters, digits):" "Логин (латиница, цифры):")" 9 60 "$_login")") || cancelled
        printf '%s' "$A_USER" | grep -Eqx '[a-z_][a-z0-9_-]{0,30}' && break
        msg "$(t Login Логин)" "$(t "Use lower-case latin letters and digits." "Используйте строчные латинские буквы и цифры.")"
    done
    tui_password "$(t "Password of $A_USER" "Пароль для $A_USER")" A_PASS
    A_HASH=$(printf '%s\n' "$A_PASS" | openssl passwd -6 -stdin)
    A_PASS=
    A_HOSTNAME=$(clean "$(dlg --title "$(t "4/4  Computer name" "4/4  Имя компьютера")" --inputbox "" 8 60 "$A_USER-pc")") || cancelled
}

tui_pro() {
    A_KERNEL=$(dlg --title "$(t Kernel Ядро)" --menu "" 11 70 2 \
        linux "$(t "latest stable (recommended)" "последнее стабильное (рекомендуется)")" \
        linux-lts "$(t "long-term support" "с долгосрочной поддержкой")") || cancelled
    A_CHANNEL=$(dlg --title "$(t "Update channel" "Канал обновлений")" --menu "" 12 74 3 \
        stable "$(t "stable: tested desktops, 72 h soak" "stable: проверенные окружения, выдержка 72 ч")" \
        testing "$(t "testing: passed package and boot tests" "testing: прошли тесты пакетов и загрузки")" \
        bleeding "$(t "bleeding: straight from the build farm" "bleeding: сразу со сборочной фермы")") || cancelled
    A_ISA=$(dlg --title "$(t "Instruction set" "Набор инструкций")" --menu "$(t "Detected:" "Определено:") $F_ISA" 11 70 3 \
        auto "$(t "as detected" "как определено")" x86-64 "$(t "any 64-bit CPU" "любой 64-битный CPU")" \
        x86-64-v3 "AVX2 (Haswell+, Zen+)") || cancelled
    A_SWAP=$(dlg --title "$(t Swap Подкачка)" --menu "" 12 74 3 \
        zram "$(t "zram only (fast, recommended)" "только zram (быстро, рекомендуется)")" \
        zram+file "$(t "zram + swap file (hibernation)" "zram + файл подкачки (гибернация)")" \
        none "$(t "none" "без подкачки")") || cancelled
    A_PACKAGES=$(clean "$(dlg --title "$(t Packages Пакеты)" --inputbox "$(t "Extra packages (space separated):" "Дополнительные пакеты (через пробел):")" 9 70)") || cancelled
    A_SERVICES=$(clean "$(dlg --title "$(t Services Сервисы)" --inputbox "$(t "Extra runit services, e.g. sshd chronyd:" "Дополнительные сервисы runit, например sshd chronyd:")" 9 70)") || cancelled
    if dlg --title autologin --defaultno --yesno "$(t "Log in automatically?" "Входить автоматически?")" 7 50; then A_AUTOLOGIN=true; else A_AUTOLOGIN=false; fi
}

# Show the generated system.toml; pros may edit it (checked by rover).
tui_review() {
    plan_load "$QI_WORK/plan.toml"
    plan_system_toml >"$QI_WORK/system.toml"
    if [ "$A_MODE" = pro ] && dlg --title system.toml --defaultno --yesno \
        "$(t "Edit system.toml before installing?" "Отредактировать system.toml перед установкой?")" 7 60; then
        while :; do
            ${EDITOR:-vi} "$QI_WORK/system.toml"
            "$ROVER" --config "$QI_WORK/system.toml" --profiles "$QI_PROFILES" check >"$QI_WORK/check" 2>&1 && break
            dlg --title "rover check" --textbox "$QI_WORK/check" 20 76 || true
        done
        QI_SYSTEM_TOML=$QI_WORK/system.toml
    fi
    dlg --title "$(t "Your system" "Ваша система") - /etc/qxd/system.toml" --exit-label "$(t Next Далее)" \
        --textbox "$QI_WORK/system.toml" 24 78 || true
    dlg --title "$(t "Ready" "Всё готово")" --defaultno --yesno \
        "$(t "ALL DATA ON $A_DISK WILL BE ERASED. Install Qxd Linux now?" "ВСЕ ДАННЫЕ НА $A_DISK БУДУТ УДАЛЕНЫ. Установить Qxd Linux?")" 8 70 || cancelled
}

tui_main() {
    tui_language
    tui_keyboard
    tui_disk
    tui_desktop
    tui_user
    [ "$A_MODE" != pro ] || tui_pro
    A_REPO_URL=$QI_REPO_URL A_REPO_KEY=$QI_REPO_KEY
    plan_write >"$QI_WORK/plan.toml"
    if [ "$A_WIPE" = false ]; then
        sed -i "s|^wipe = true$|wipe = false\nroot_partition = $(tq "$A_ROOT_PART")\nesp_partition = $(tq "$A_ESP_PART")\nformat_esp = $A_FORMAT_ESP|" "$QI_WORK/plan.toml"
    fi
    tui_review
}
