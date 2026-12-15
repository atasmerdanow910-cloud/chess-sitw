<p align="center"><img src="branding/qxd-banner.png" alt="Qxd Linux" width="720"></p>

# Qxd Linux

Дистрибутив, собираемый с нуля, в духе LFS: не на базе Debian, Arch или другого
дистрибутива. Без systemd и без GCC: glibc 2.44, собранная LLVM/Clang, init — runit,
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
| [`docs/`](docs/ARCHITECTURE.md) | архитектура: тулчейн, хранилище и поколения, сборка, ядро, runit, графический стек, live-носитель и установщик |
| [`rover/`](rover) | пакетный менеджер: хранилище `/qxd/store`, поколения, транзакции и откат, рецепты `QBUILD`, подписанный репозиторий |
| [`installer/`](installer) | `qxd-install`: «Готовая система» (диск, имя, пароль — всё остальное само), «Собери сам» (меню как у void-installer, LUKS2, разделы, затем chroot) и ручная установка по шагам |
| [`live/`](live) | live-носители: `mklive.sh --edition base\|desktop` собирает `qxd-base-x86_64.iso` и `qxd-desktop-kde-wm-x86_64.iso` для DVD и флешки (BIOS + UEFI), русское меню Limine, initramfs `qxd-live-init` на C, пакет `qxd-live` |
| [`recipes/`](recipes) | рецепты пакетов `QBUILD` с патчами (пока Limine) |
| [`profiles/`](profiles) | профили рабочих столов и оконных менеджеров: Plasma, GNOME, XFCE, LXQt, Cinnamon, MATE, Budgie, Hyprland, niri, sway, i3, bspwm, dwm, Openbox |
| [`system/`](system) | `qxd-boot` (PID 1: выбор поколения и автоматический откат), стадии runit, базовые сервисы |
| [`kernel/`](kernel) | ядро: конфиг из фрагментов поверх `allnoconfig`, проверка, сборка Clang, тест загрузки в QEMU |
| [`bootstrap/`](bootstrap) | бутстрап: Stage 0 (LLVM хоста, sysroot с glibc 2.44, llvm-libgcc, libc++), список исходников и их проверка (`fetch.sh`) |
| [`branding/`](branding) | логотип (неоновая планета с кольцом), иконки, баннер, палитра — `gen_brand.py` |

## Тесты

```sh
sh rover/tests/run.sh        # 162 проверки: сборка пакетов, репозиторий, поколения, откат, несколько сеансов
sh system/tests/run.sh       # 38: qxd-boot, стадии runit, сервисы (root: unshare)
sh installer/tests/run.sh    # 100: план, оба сценария TUI, настоящая установка на loop (root)
sh kernel/tests/run.sh       # 71: слияние и проверка фрагментов конфига ядра
sh kernel/tests/smoke.sh out/arch/x86/boot/bzImage [MODDIR]   # 20: загрузка ядра в QEMU
sh live/tests/run.sh BZIMAGE MODDIR LIMINE_BIN   # 91: оба ISO в QEMU — DVD, флешка, RAM, BIOS и UEFI
sh bootstrap/tests/stage0.sh  # 65: sysroot Stage 0 — glibc, llvm-libgcc, libc++ (root: chroot)
sh installer/tests/screens.sh КАТАЛОГ            # снимки экранов установщика (PNG)
SHOTS=КАТАЛОГ sh live/tests/run.sh ...           # и снимки меню загрузчика
```

Нужны POSIX `sh`, `awk`, `zstd`, `tar`, `openssl`; установщику — `sfdisk`, `mkfs.*`,
`btrfs-progs`, `cryptsetup`, `dialog`; тестам ядра и носителя — `qemu-system-x86_64`, `cpio`,
`squashfs-tools`, `xorriso`, `b2sum`, для UEFI — OVMF. Тесты установщика с
`TEST_PYTHON=<python с pyte>` ещё и проходят все экраны TUI в настоящем терминале.

Попробовать установщик без диска и без root: `sh installer/qxd-install --dry-run` — он
покажет стартовый экран с выбором «Готовая система / Собери сам / Вручную» и напечатает
команды вместо того, чтобы их выполнять.

## Состояние (декабрь 2026)

Готово и проверено тестами:

- **rover** — хранилище, поколения, атомарное переключение, откат, восстановление после
  обрыва питания, подписанный репозиторий, воспроизводимая сборка пакетов из `QBUILD`,
  меню загрузки с параметрами машины (LUKS, гибернация) из `/etc/fstab` и `/etc/crypttab`.
- **qxd-install** — стартовый экран с двумя сценариями: «Готовая система» (3 экрана: диск,
  имя и пароль, «Установить») и «Собери сам» (меню как у void-installer, затем chroot);
  предварительная проверка до изменения диска, настоящая установка на loop-устройство (btrfs с
  подтомами, swap-файл для гибернации, ESP), офлайн-установка из хранилища live-сессии.
- **Live-носители** — `live/mklive.sh --edition base|desktop`: `qxd-base-x86_64.iso`
  (консольная система: ядро, runit, сеть, rover, qxd-install) и
  `qxd-desktop-kde-wm-x86_64.iso` (поколение Desktop: KDE Plasma, Hyprland, niri, sway, i3 в
  SDDM, плюс поколение Base из тех же пакетов). Меню Limine на русском — свой шрифт Terminus в
  раскладке CP866, свой патч Limine для строки обратного отсчёта, хэши BLAKE2b всех файлов.
  Оба образа загружаются в QEMU с DVD, с флешки, из RAM, через BIOS и UEFI (91 проверка).
- **Загрузка** — `qxd-boot`, стадии runit, базовые сервисы (udev, zram, dbus, elogind,
  greetd/SDDM, NetworkManager, earlyoom).
- **Ядро 7.3.9** — конфиг из фрагментов, собрано clang 23.1.7 с ThinLTO и kCFI, грузится в
  QEMU до `qxd-boot` и выбранного поколения.
- **Stage 0** — clang/lld 23.1.7 из исходников и sysroot цели `x86_64-qxd-linux-gnu`:
  glibc 2.44, собранная clang'ом; llvm-libgcc (`libgcc_s.so.1` из LLVM libunwind);
  libc++abi/libc++ с нашим патчем для `pthread_cancel` через C++-код; локали C, en_US, ru_RU.
  Ни одного бинарника GCC; программы на C и C++ работают в chroot sysroot (65 проверок).

Ещё нет: Stage 1 (кросс-сборка самодостаточного rootfs) и Stage 2 (нативная пересборка в
стерильном chroot, бинарный репозиторий). Поэтому оба ISO пока собираются из тестовых пакетов
вокруг настоящих ядра, Limine и qxd-boot; конфиги настоящих носителей (`live/base.toml`,
`live/desktop.toml`) уже называют пакеты дистрибутива.

Сборочная песочница, в которой это делалось, не пускает на `ftp.gnu.org`, `cdn.kernel.org`,
`www.linuxfromscratch.org`, `smarden.org`, `sourceware.org` и серверы ключей. Поэтому LLVM,
ядро и Limine берутся с GitHub (их подписи ещё не проверены), а glibc и Terminus — из архива
Ubuntu, байт в байт апстримные тарболы, с проверкой цепочки подписей Ubuntu, а для glibc ещё
и подписи апстрима (см. `bootstrap/sources`): ни одно значение не взято «по памяти».
