<p align="center"><img src="branding/qxd-logo-light.svg" alt="Qxd Linux" width="360"></p>

# Qxd Linux

Дистрибутив, собираемый с нуля, в духе LFS: не на базе Debian, Arch или другого
дистрибутива. Без systemd и без GCC в системе пользователя: musl + LLVM/Clang, init — runit,
собственный пакетный менеджер **rover** и установщик **qxd-install**. Пользователь получает
готовые бинарные пакеты, а при желании пересобирает любой пакет под своё железо.

Подробная архитектура — [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

## Debian + Gentoo + NixOS

| Откуда | Что взято | Где в Qxd |
|---|---|---|
| Debian | строгая политика пакетов, подписанный репозиторий, стабильные снимки | `rover lint`, подписанный индекс, снимки репозитория |
| Gentoo | Clang/LLVM, ThinLTO/PGO, уровни ISA, локальная пересборка с «опциями» (аналог USE) | `rover build`, `options`, варианты x86-64 / x86-64-v3 |
| NixOS | один файл `/etc/qxd/system.toml`, неизменяемое хранилище, поколения, атомарное переключение и мгновенный откат | `rover switch` / `rollback`, `qxd-boot`, меню загрузки по поколениям |

## Что в репозитории

| Каталог | Что там |
|---|---|
| [`docs/`](docs/ARCHITECTURE.md) | архитектура: тулчейн, хранилище и поколения, сборка, ядро, runit, графический стек, установщик |
| [`rover/`](rover) | пакетный менеджер: хранилище `/qxd/store`, поколения, транзакции и откат, рецепты `QBUILD`, подписанный репозиторий |
| [`installer/`](installer) | `qxd-install`: режимы «Новичок» (4 экрана) и «Профи» (LUKS2, разметка, ядро, сервисы) |
| [`profiles/`](profiles) | профили рабочих столов и оконных менеджеров: Plasma, GNOME, XFCE, LXQt, Cinnamon, MATE, Budgie, Hyprland, niri, sway, i3, bspwm, dwm, Openbox |
| [`system/`](system) | `qxd-boot` (PID 1: выбор поколения и автоматический откат), стадии runit, базовые сервисы |
| [`kernel/`](kernel) | ядро: конфиг из фрагментов поверх `allnoconfig`, проверка, сборка Clang, тест загрузки в QEMU |
| [`bootstrap/`](bootstrap) | бутстрап тулчейна: LLVM stage 1, список исходников и их проверка (`fetch.sh`) |
| [`branding/`](branding) | логотип |

## Тесты

```sh
sh rover/tests/run.sh        # 107 проверок: сборка пакетов, репозиторий, поколения, откат
sh system/tests/run.sh       # 35: qxd-boot, стадии runit, сервисы (root: unshare)
sh installer/tests/run.sh    # 66: план, отказы, настоящая установка на loop-устройство (root)
sh kernel/tests/run.sh       # 69: слияние и проверка фрагментов конфига ядра
kernel/tests/smoke.sh out/arch/x86/boot/bzImage   # 15: загрузка ядра в QEMU
```

Нужны POSIX `sh`, `awk`, `zstd`, `tar`, `openssl`; установщику — `sfdisk`, `mkfs.*`,
`btrfs-progs`, `cryptsetup`, `dialog`; тесту ядра — `qemu-system-x86_64`, `cpio`. Тесты
установщика с `TEST_PYTHON=<python с pyte>` ещё и проходят все экраны TUI в настоящем
терминале.

## Состояние (декабрь 2026)

Готово и проверено тестами:

- **rover** — хранилище, поколения, атомарное переключение, откат, восстановление после
  обрыва питания, подписанный репозиторий, воспроизводимая сборка пакетов из `QBUILD`,
  меню загрузки с параметрами машины (LUKS, гибернация) из `/etc/fstab` и `/etc/crypttab`.
- **qxd-install** — TUI, план установки, предварительная проверка до изменения диска,
  настоящая установка на loop-устройство (btrfs с подтомами, swap-файл для гибернации, ESP).
- **Загрузка** — `qxd-boot`, стадии runit, базовые сервисы (udev, zram, dbus, elogind,
  greetd, NetworkManager, earlyoom).
- **Ядро 7.3.9** — конфиг из фрагментов, собрано clang 23.1.7 с ThinLTO и kCFI, грузится в
  QEMU до `qxd-boot` и выбранного поколения.
- **Тулчейн stage 1** — clang/lld 23.1.7, собранные из исходников, с целью
  `x86_64-qxd-linux-musl`.

Ещё нет: musl и остальной stage 1 (compiler-rt, libc++), пакеты под цель, бинарный
репозиторий, ISO, сборка графических профилей.

Сборочная песочница, в которой это делалось, не пускает на `ftp.gnu.org`, `cdn.kernel.org`,
`www.linuxfromscratch.org`, `smarden.org`, `sourceware.org`, а `musl.libc.org` и серверы
ключей подписи нет в её списке разрешённых. Поэтому исходники берутся с GitHub, подписи LLVM и
ядра ещё не проверены, а контрольная сумма musl не записана (см. `bootstrap/sources`): ни одно
значение не взято «по памяти».
