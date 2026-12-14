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

Ключи, которые читает `rover`: `inherits`, `packages`, `services`, `user_services`,
`display_manager`, `session`. Остальные (`title`, `summary`, `kind`, `weight`, `order`,
`min_ram_mb`, `status`, `portals`, `polkit_agent`, `locker`, `keyring`) читают
установщик и `qxd-session`.
