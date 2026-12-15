# Профили Qxd Linux

Профиль — часть системы, которую не надо описывать вручную: пакеты, сервисы runit,
пользовательские сервисы (turnstile), дисплей-менеджер, сеанс, порталы, polkit-агент,
локер и keyring. Профили поставляются пакетом `qxd-profiles` вместе со снимком
репозитория, поэтому их версии всегда совпадают с версиями пакетов (как модули NixOS).

В `/etc/qxd/system.toml` профиль выбирается одной строкой:

```toml
[desktop]
profile = "hyprland"
```

| Файл | Что это |
|---|---|
| `base.toml` | минимальная загружаемая система (есть всегда) |
| `minimal.toml` | консоль + сеть (dhcpcd, iwd) |
| `desktop.toml` | общее для всех графических: dbus, elogind, polkit, PipeWire, порталы, NetworkManager, шрифты |
| `wayland-wm.toml`, `x11-wm.toml` | общие части оконных менеджеров |
| `plasma` `gnome` `xfce` `lxqt` `cinnamon` `mate` `budgie` | окружения рабочего стола |
| `hyprland` `niri` `sway` `labwc` `i3` `bspwm` `dwm` `openbox` | оконные менеджеры |
| `map.toml` | значения `[hardware]`, `[storage]`, ядра, загрузчика и дисплей-менеджера → пакеты и сервисы |

Несколько сеансов в одной системе — рабочий стол и оконные менеджеры, выбор на экране входа
(так собран Desktop-образ):

```toml
[desktop]
profile = "plasma"                              # сеанс по умолчанию
sessions = ["hyprland", "niri", "sway", "i3"]  # ещё сеансы, выбор в SDDM
display_manager = "sddm"
```

Ключи, которые читает `rover`: `inherits`, `packages`, `services`, `user_services`,
`display_manager`, `session`, `session_file` (файл сеанса для дисплей-менеджера; по
умолчанию `<имя профиля>.desktop`). Остальные (`title`, `summary`, `kind`, `weight`, `order`,
`min_ram_mb`, `status`, `portals`, `polkit_agent`, `locker`, `keyring`) читают
установщик и `qxd-session`.
