# Qxd Linux — инженерная архитектура

Версия документа: 0.3 (декабрь 2026). Статус: проектирование + рабочий прототип
(`rover`, `qxd-install`, бутстрап stage 1). Код прототипа лежит в этом репозитории;
ссылки на файлы даны по ходу текста.

---

## 0. Суть

Qxd — независимый дистрибутив, собранный с нуля на **LLVM/Clang + musl**, с init **runit**,
без systemd и без GCC. Архитектура объединяет три модели:

| Откуда | Что берём | Как реализовано у нас |
|---|---|---|
| NixOS | атомарность, поколения, откат, декларативность, воспроизводимость | неизменяемое хранилище `/qxd/store` + поколения `/qxd/gens/N`; всё состояние ОС описано в `/etc/qxd/system.toml`; переключение поколения = одна атомарная операция `rename(2)`; автоматический откат при неудачной загрузке |
| Gentoo | оптимизация под железо, свобода сборки | конвейер Clang/LLVM с ThinLTO, PGO и BOLT, репозитории под уровни ISA (x86-64 и x86-64-v3), «опции» пакета (аналог USE-флагов), локальная пересборка любого пакета, которая встраивается в поколение |
| Debian | политика пакетирования, совместимость, стабильность | строгая политика (именование библиотек по soname, `-dev`/`-doc`, только `/usr` в пакетах, lint в CI), одна версия библиотеки на снимок репозитория, управляемые ABI-переходы, каналы `bleeding → testing → stable` с автоматическими гейтами |

Главное отличие от NixOS: поколение собирается **не** в виде путей `/nix/store/<hash>`, вшитых в
бинарники через RPATH, а в виде обычной FHS-иерархии `/usr` из **жёстких ссылок** на файлы
хранилища. Поэтому любой софт, включая готовые бинарники, AppImage и скрипты из интернета,
видит привычные `/usr/bin`, `/usr/lib`, `/usr/share` (совместимость уровня Debian). При этом
`/usr` неизменяем и переключается атомарно, как в NixOS.

---

## 1. Что гарантируется, а что нет

«Ни одного бага» не может гарантировать ни один дистрибутив. Архитектура гарантирует
**инварианты**, благодаря которым баг не превращается в сломанную систему:

1. **Атомарность.** Поколение либо полностью собрано и проверено, либо не существует. Активное
   поколение никогда не изменяется на месте.
2. **Загружаемость.** Всегда есть поколение, помеченное как успешно загрузившееся. Если новое
   поколение не дошло до отметки «загрузка успешна» за N попыток, следующая загрузка
   автоматически уходит на последнее рабочее (§3.6).
3. **Согласованность.** В одном снимке репозитория каждая библиотека представлена одной версией
   (на каждый soname), все обратные зависимости пересобраны и прошли тесты (§4.5, §3.9).
4. **Воспроизводимость.** Пакет однозначно определяется рецептом, хешами исходников и хешами
   входных пакетов (input hash). Ферма проверяет побитовую воспроизводимость двойной сборкой.

Честные ограничения выбранной архитектуры:

- **musl.** Проприетарный драйвер NVIDIA (его userspace собран под glibc) на хосте работать
  не будет. Для NVIDIA: NVK (Vulkan) + nouveau с GSP-прошивкой, хорошо работает на Turing и новее.
  Steam и прочий проприетарный glibc-софт ставится через Flatpak: у Flatpak свои рантаймы с glibc
  и заодно песочница.
- **GNOME.** Начиная с GNOME 49 gnome-session лишился встроенного (builtin) механизма запуска
  сессии и опирается на `systemd --user`; GDM тоже всё сильнее завязан на компоненты systemd.
  Поэтому GNOME без systemd — это наш собственный слой совместимости (§5.9), а не бесплатная
  поддержка «из коробки». В матрице DE это помечено как пункт риска.

---

## 2. Тулчейн, бутстрап, корневая ФС

### 2.1 Почему musl, а не glibc

| Критерий | musl | glibc |
|---|---|---|
| Сборка Clang'ом | штатно | требует GCC; поддержка clang в апстриме неполная. Противоречит требованию «без gcc» |
| Размер и память | `libc.so` ≈ 0,7 МБ; маленький RSS; быстрый старт процессов, хорошо видный на слабом железе | ≈ 2+ МБ, ld.so.cache, NSS-модули, locale-archive |
| Статическая линковка (initramfs, `qxd-boot`, `rover`) | корректная и маленькая | проблемная (NSS, iconv, dlopen) |
| Совместимость с чужими glibc-бинарниками | нет (частично через gcompat) | полная |
| Локали | UTF-8, переводы через gettext, без LC_COLLATE | полные |
| malloc | mallocng: экономный, медленнее при многопоточной нагрузке | ptmalloc |

Решение: **musl**. Совместимость с glibc-миром обеспечивают Flatpak (glibc-рантаймы и
песочница) и gcompat для простых консольных бинарников. По аллокатору: этап 1 —
mallocng, этап 3 — mimalloc внутри libc, но только после бенчмарков на целевом
железе, где он даёт прирост (Qt/GTK-приложения).

### 2.2 Состав тулчейна

- **Компилятор и линковщик:** clang/clang++, lld. Вместо GNU binutils — llvm-ar, llvm-nm,
  llvm-objcopy, llvm-strip, llvm-readelf.
- **Рантайм:** compiler-rt (builtins, crtbegin/crtend), libunwind, libc++abi, libc++.
  libgcc и libstdc++ в системе нет вообще.
- **Триплет:** `x86_64-qxd-linux-musl`. Динамический загрузчик: `/lib/ld-musl-x86_64.so.1`.
- **У пользователя компилятора нет.** В базовой системе только рантайм: musl, libc++.so.1,
  libc++abi.so.1, libunwind.so.1 (≈ 2 МБ). Тулчейн ставится по желанию одной строкой
  `@devel` в конфиге, для профи (§4.4).

### 2.3 Бутстрап с нуля

| Стадия | Что строим | Чем | Где | Скрипты |
|---|---|---|---|---|
| S0 | clang + lld + llvm-tools stage-1 (бинарники хоста, цель по умолчанию musl) | компилятор хоста | `$QXD_ROOT/tools` | `bootstrap/stage1/01-llvm-host.sh` (**запущено**) |
| S1 | sysroot: заголовки Linux → заголовки musl → compiler-rt builtins+crt → musl → libunwind/libc++abi/libc++ → проверка hello C/C++ | stage-1 clang | `$QXD_ROOT/usr` | `bootstrap/stage1/02…07` |
| S2 | кросс-сборка build-root: LLVM для цели, make, cmake, ninja, python, perl, bash, coreutils, sed, grep, gawk, tar, xz, zstd, pkgconf, bison, flex и др. | stage-1 clang (кросс) | `$QXD_ROOT` | `bootstrap/stage2/` |
| S3 | нативная пересборка всего через `rover build` в чистом chroot. Затем пересборка LLVM самим собой: сравнение stage-2/stage-3 clang — проверка неподвижной точки | нативный clang | ферма | `recipes/` |
| S4 | поколение `base` + профили → live-ISO и образы | `rover`, `qxd-install` | ферма | `iso/` |

После S3 ни одного байта, скомпилированного компилятором хоста, в системе не остаётся.

### 2.4 Иерархия корневой ФС

```
/
├── bin  -> usr/bin          # merged /usr: bin, sbin, lib сведены в /usr
├── sbin -> usr/bin          # sbin тоже в usr/bin (один каталог исполняемых)
├── lib  -> usr/lib          # /lib/ld-musl-x86_64.so.1 → usr/lib/libc.so
├── lib64 -> usr/lib
├── usr  -> run/qxd/booted/usr     # ← вид загруженного поколения (только чтение)
├── qxd/                     # системная область Qxd (на корневой ФС)
│   ├── store/               # неизменяемое хранилище пакетов, адресуемое по содержимому
│   │   └── 3f9c…e1-zstd-1.5.7-1/
│   │       ├── .qxd/meta    # метаданные (зависимости, provides, sysusers…)
│   │       ├── .qxd/files   # манифест: тип, права, размер, sha256 каждого файла
│   │       └── usr/…        # полезная нагрузка (только /usr — правило политики)
│   ├── gens/                # поколения системы
│   │   ├── 41/  42/         # каждое: usr/ (ферма жёстких ссылок), etc/, sv/, packages, config, meta
│   │   └── current -> 42    # поколение по умолчанию для следующей загрузки
│   ├── state/               # счётчики загрузок, отметки «загрузка успешна», журнал транзакций
│   └── cache/               # скачанные .qpkg, индексы репозитория
├── etc/                     # конфигурация администратора
│   ├── qxd/system.toml      # ЕДИНСТВЕННЫЙ источник истины о составе системы
│   └── …                    # управляемые файлы — симлинки в /run/qxd/booted/etc/…;
│                            # правка вручную = замена симлинка своим файлом (переопределение)
├── var/                     # состояние: /var/lib, /var/log, /var/cache; /var/service → сервисы runit
├── run/                     # tmpfs: /run/qxd/booted -> ../../qxd/gens/N, обёртки setuid
├── home/  root/  srv/
└── tmp/                     # tmpfs
```

Ключевые свойства:

- **`/usr` неизменяем.** Во время работы `/qxd` смонтирован только для чтения. `rover` работает
  в собственном mount namespace (`unshare -m`), где `/qxd` перемонтирован на запись. Случайный
  `sudo make install` в `/usr` невозможен; для этого есть `/usr/local → /var/usrlocal`.
  `/opt → /var/opt`.
- **Пакеты не кладут файлы в `/etc`.** Значения по умолчанию лежат в `/usr/share/…`
  (stateless). Файлы, которые программа обязана читать из `/etc`, пакет кладёт в
  `/usr/share/qxd/etc-defaults/<путь>`. Генератор поколения собирает из них слой `gens/N/etc/`,
  а в `/etc` появляются симлинки на `/run/qxd/booted/etc/<путь>`. Поэтому переключение
  поколения переключает и управляемые конфиги. Конфликтов `.dpkg-new` и `.pacnew` при
  обновлении не бывает: администратор переопределяет файл, заменяя симлинк своим файлом, и
  `rover etc-diff` показывает, что изменилось в дефолте.
- **В хранилище нет setuid-бит.** Программы, которым нужны привилегии (`sudo`, `passwd`,
  `ping`…), при активации копируются в `/run/qxd/wrappers/bin` (отдельный tmpfs, допускающий
  suid) с нужным битом или file capability. Хранилище остаётся «чистым», а старые уязвимые
  setuid-копии не переживают сборку мусора.

---

## 3. rover: хранилище, поколения, транзакции

### 3.1 Модель

```
system.toml ──► вычисление ──► замыкание пакетов ──► хранилище ──► поколение N+1 ──► активация
  (профиль,        (профили,      (резолвер по        (скачать,      (ферма ссылок,      (live или
   железо,          железо,        снимку             проверить,      слой /etc,          на следующую
   пакеты,          сервисы)       репозитория)       распаковать)    сервисы, кеши)      загрузку)
   сервисы)
```

Поколение не устанавливается инкрементально. Оно **собирается целиком** рядом с работающим и
затем атомарно включается. Поэтому нет проблем порядка установки, частично обновлённых
библиотек и «полуобновлённой» системы при обрыве питания.

### 3.2 Формат пакета `.qpkg`

`<name>-<version>-<rev>.<isa>.qpkg` — tar, сжатый zstd (быстрая распаковка, важна для слабых
CPU; уровень 19 с `--long` на ферме).

```
.qxd/meta     — первая запись архива; key=value, UTF-8
.qxd/files    — манифест (см. ниже)
.qxd/hooks    — необязательно: только декларации (sysusers, tmpfiles, triggers), без кода
usr/…         — полезная нагрузка; любые пути вне usr/ запрещены политикой
```

`.qxd/meta`:
```
name=libzstd1
version=1.5.7
rev=1
arch=x86_64
isa=x86-64-v3
summary=Zstandard compression library
license=BSD-3-Clause OR GPL-2.0-only
origin=zstd                       # рецепт, из которого собран (подпакет)
depends=musl so:libc++.so.1       # явные и автоматически найденные зависимости
provides=so:libzstd.so.1          # автоматически по ELF SONAME
conflicts=
sysusers=                         # декларации системных пользователей: name:uid:gid:home
tmpfiles=                         # каталоги состояния: d /var/lib/foo 0755 root root
activation=live                   # live | boot (см. §3.5)
input=9c1d…                       # input hash: рецепт + исходники + входные пакеты + флаги
built=2026-12-14T21:00:00Z
```

`.qxd/files`: одна строка на объект, поля разделены табуляцией:
`тип  права  размер  sha256  путь  [цель симлинка]`, где тип = `f|d|l`.

**Идентификатор пакета в хранилище** — `sha256(meta ‖ files)` (первые 16 hex) + имя и версия:
`/qxd/store/3f9c1d2e8b7a60e1-libzstd1-1.5.7-1`. Одинаковое содержимое даёт один и тот же путь
(дедупликация), а повреждение любого файла обнаруживается командой `rover verify`.

### 3.3 Автоматические зависимости

- **`so:`** — при сборке сканируются ELF (`llvm-readelf -d`): записи `NEEDED` становятся
  зависимостями `so:libX.so.N`, `SONAME` — предоставлениями. Ручной список зависимостей
  нужен только для того, что не видно из ELF.
- **`cmd:`** — интерпретаторы скриптов (`#!/usr/bin/python3` → `cmd:python3`).
- **`pc:`** — для `-dev` пакетов: `Requires:` из `.pc` файлов.

### 3.4 Поколение

Сборка поколения N+1 (`rover switch`):

1. Вычислить замыкание пакетов (§3.8). Скачать недостающие, проверить sha256 по подписанному
   индексу, распаковать в `/qxd/store/<id>/` (во временный каталог, затем `rename`).
2. Проверить конфликты файлов: объединение манифестов, `sort | uniq -d` по путям файлов
   (каталоги могут совпадать). Любой конфликт — ошибка, поколение не создаётся.
3. Создать `gens/N+1.tmp/usr` как ферму жёстких ссылок (`cp -al` из каждого пакета). Ссылка —
   это только запись каталога: ≈ 200 тыс. файлов связываются за секунды, данные не копируются.
4. Запустить **генерационные триггеры**: кеши, которые зависят от набора пакетов
   (`icon-theme.cache`, `mime.cache`, `gschemas.compiled`, `giomodule.cache`,
   `loaders.cache` gdk-pixbuf, `hwdb.bin`, `modules.dep`). Перед запуском выход триггера
   удаляется (unlink), так что триггер пишет **новый** файл и не может испортить хранилище
   через жёсткую ссылку. Пакетам запрещено содержать выходы триггеров (lint).
5. Сгенерировать `gens/N+1.tmp/etc/` из `etc-defaults` пакетов и из конфига: hostname,
   hosts, fstab, профиль локали, `localtime`, sysctl, zram, sudo/doas, rc.conf.
6. Сгенерировать набор сервисов `gens/N+1.tmp/sv.list` из конфига и профиля.
7. Записать `packages` (список id), копию `system.toml`, `meta` (родитель, ядро, дата, политика
   активации). Сделать `fsync` и `rename(gens/N+1.tmp, gens/N+1)`: поколение появилось атомарно.

### 3.5 Активация

```
/usr          -> run/qxd/booted/usr
/run/qxd/booted -> ../../qxd/gens/N      (tmpfs, задаётся при загрузке и при live-переключении)
/qxd/gens/current -> N                   (на диске, поколение по умолчанию)
```

**Live-переключение** — `symlink(tmp) + rename(tmp, /run/qxd/booted)`: одна атомарная
операция. Новые процессы видят новое поколение. Уже запущенные держат открытые inode старого
поколения, а оно не удаляется до сборки мусора.

**Политика активации** вычисляется автоматически:

- `live` — если транзакция не заменяет ни одну разделяемую библиотеку, которая сейчас
  отображена в память запущенными процессами (проверка по `/proc/*/maps`), и не затрагивает
  пакеты с `activation=boot` (ядро, musl, mesa, Qt/GTK, dbus, elogind, прошивки).
- `boot` — иначе. Поколение становится `current`, а работающая система остаётся на старом.
  Пользователь получает «перезагрузитесь, чтобы применить». Так исключаются баги «смешанного»
  состояния, когда старый Plasma подгружает новый Qt-плагин. Профи может принудительно
  указать `--live`.

**Сервисы runit при переключении.** Тонкость: `runsvdir` различает сервисы по inode каталога.
Если `/var/service/dbus` указывал бы в каталог поколения, при каждом переключении менялся бы
inode, и runsvdir перезапускал бы **все** сервисы, включая dbus (это убило бы сессии).
Поэтому каталоги сервисов стабильны и живут в `/var/lib/qxd/sv/<name>/`:

```
/var/lib/qxd/sv/dbus/
├── run        -> /usr/share/qxd/sv/dbus/run       # содержимое скрипта берётся из поколения
├── finish     -> /usr/share/qxd/sv/dbus/finish
├── log/run    -> /usr/share/qxd/sv/dbus/log/run
└── supervise  -> /run/runit/supervise.dbus
/var/service/dbus -> /var/lib/qxd/sv/dbus          # включён
```

Активация делает diff набора сервисов: новые включает симлинком, удалённые выключает. Если
изменился `run`, перезапускает только сервисы с пометкой `restart=safe`. Для dbus, elogind и
udevd изменение откладывается до перезагрузки.

### 3.6 Загрузка поколения и автоматический откат

Пункт меню загрузчика (Limine) на каждое из последних K поколений:

```
/Qxd — поколение 42 (2026-12-14, ядро 7.3.2)
    protocol: linux
    path: boot():/qxd/7.3.2/vmlinuz
    cmdline: root=UUID=… rw rootflags=subvol=@ init=/qxd/gens/42/usr/lib/qxd/qxd-boot qxd.gen=42 quiet loglevel=3
```

Командная строка собирается из двух источников. Общие для всех машин параметры
(`kernel_cmdline`, `auto_rollback`) берутся из `system.toml`. **Факты конкретной машины**
rover выводит из стандартных файлов, как NixOS держит их в `hardware-configuration.nix`:

| Источник | Параметр |
|---|---|
| строка `/` в `/etc/fstab` | `root=`, `rootflags=subvol=` |
| строки `/etc/crypttab` с опцией `x-initrd.attach` | `qxd.luks=ИМЯ:УСТРОЙСТВО` (их открывает initramfs) |
| первый swap-файл в `/etc/fstab` | `resume=` и `resume_offset=` (смещение вычисляется при каждом обновлении меню: `btrfs inspect-internal map-swapfile` или `filefrag`) |

Поэтому один и тот же `system.toml` переносится между машинами. После ручной правки
`/etc/fstab` или `/etc/crypttab` меню пересобирает `rover boot`.

`qxd-boot` — крошечный статический (musl) PID 1-трамплин, работающий до runit:

1. Смонтировать `/run` (tmpfs), прочитать `qxd.gen` из `/proc/cmdline`.
2. Счётчик попыток в `/qxd/state/boot/<N>`. Если поколение ещё не подтверждено, а попыток ≥ 2,
   **сам** выбрать последнее подтверждённое поколение (запасное) и записать причину для
   уведомления.
3. Создать `/run/qxd/booted -> ../../qxd/gens/<выбранное>`, смонтировать `/qxd` только для
   чтения, выполнить `exec /usr/bin/runit-init`.

Подтверждение: сервис `qxd-boot-ok` вызывает `rover boot-ok`, когда система поднялась
(дисплей-менеджер, а без него первый getty, проработал 30 с без перезапуска).

Уточнения реализации (`system/qxd-boot/qxd-boot.c`, статический, ≈ 200 строк):
- откатывается только **пункт по умолчанию** (`qxd.gen` = `gens/current`): поколение, выбранное
  в меню вручную, загружается как просили;
- `qxd.autorollback=0` в командной строке — загрузить N, несмотря на неудачи;
- причина отката печатается на консоль и кладётся в `/run/qxd/fallback`;
- `qxd.gen` — только число; если поколения нет, грузится `current` с объяснением;
- PID 1 не завершается никогда: без runit — аварийная оболочка, без неё — `pause()`.

**Активация при загрузке.** `/usr` и управляемые файлы `/etc` следуют за `/run/qxd/booted`
сами. Но новые и удалённые ссылки `/etc`, системные пользователи, tmpfiles и набор сервисов
поколения, которое загрузилось после `switch --boot`, отката или выбора в меню, ещё не
применены. Это делает `rover activate` в stage 1 (после `mount -a`: он создаёт домашние
каталоги и пути в `/var`). Если загруженное поколение уже активировано, команда ничего не
делает.

Это работает на BIOS и UEFI и не требует поддержки со стороны загрузчика. Отдельный случай —
**ядро паникует раньше `qxd-boot`**. На UEFI новое ядро загружается первый раз через
одноразовую переменную `BootNext` (`efibootmgr -n`), а постоянный `BootOrder` указывает на
проверенный пункт. Паника → `panic=10` → перезагрузка на проверенное ядро. На BIOS остаётся
ручной выбор в меню (все поколения в меню видны).

Ядра на ESP хранятся по версиям (`/qxd/<kver>/`). Сборщик мусора не удаляет ядро, пока на него
ссылается хоть одно сохранённое поколение, поэтому загрузка старого поколения всегда находит
своё ядро и свой `/usr/lib/modules/<kver>`.

### 3.7 Транзакционный протокол

```
rover switch
 0  LOCK      flock /qxd/state/lock
 1  SYNC      индекс снимка S: скачать, проверить подпись Ed25519 и свежесть (S не старее
              текущего — защита от атаки «заморозки»)
 2  EVAL      system.toml + профили + железо → желаемый набор (мир)
 3  SOLVE     мир × индекс(S) → замыкание; объяснимые ошибки (§3.8)
 4  PREFLIGHT место на диске, конфликты файлов, ESP для ядра, нельзя удалить ядро или musl
 5  JOURNAL   /qxd/state/journal: {tx, S, план, фаза}
 6  FETCH     параллельная докачка в /qxd/cache, проверка sha256 каждого .qpkg
 7  STORE     распаковка в store/<id>.tmp → проверка манифеста → rename
 8  BUILD     gens/N+1.tmp (ферма, триггеры, etc, сервисы) → fsync → rename
 9  ACTIVATE  live: подмена /run/qxd/booted; boot: подмена gens/current; меню загрузчика
10  COMMIT    журнал «done», история (/qxd/state/history), уведомление
```

Восстановление после сбоя (`rover recover` выполняется автоматически при следующем запуске
`rover` и в stage 1 runit):

- обрыв до шага 8 — удалить `*.tmp`. Система не менялась, хранилище только пополнилось
  (лишнее уберёт GC);
- обрыв на шаге 9 — подмена ссылки атомарна: состояние либо старое, либо новое. Журнал
  указывает, какое должно быть; меню загрузчика генерируется заново.

**Откат:** `rover rollback` — live-переключение на предыдущее поколение;
`rover rollback --boot` — откат со следующей загрузки; `rover switch --gen 37` — на любое
сохранённое. **Снимок репозитория можно зафиксировать** (`[repo] snapshot = "2026-12-14.3"`):
откатиться можно не только по поколениям, но и по времени репозитория.

Btrfs-снимки — **дополнительный** уровень: они откатывают *состояние* (`/etc`, `/var`), а не
пакеты. Пакеты атомарны на любой ФС (ext4, XFS, Btrfs), как в NixOS.

### 3.8 Разрешение зависимостей

- **Мир** — то, что пользователь хочет: профиль, пакеты по железу, `[packages].install`,
  сервисы, `-[packages].remove`. Сохраняется в поколении.
- **Снимок репозитория** согласован по-дебиановски: одно имя — одна версия. Поэтому решатель —
  детерминированный обход замыкания, а не SAT. Выбор провайдера виртуального имени (`so:`,
  `cmd:`, явный `provides`): тот, что уже есть в текущем поколении → тот, что указан
  `default_provider` в индексе → первый по алфавиту (детерминированно).
- **Конфликты:** `conflicts=` и пересечения файлов. Ошибка всегда объясняет цепочку:
  `plasma → kwin → so:libdisplay-info.so.3: нет провайдера в снимке 2026-12-14.3`.
- **Порядок установки не нужен:** поколение собирается целиком, поэтому классические проблемы
  порядка и циклов (`glibc ↔ bash` и т. п.) отсутствуют. Циклы зависимостей разрешены.

### 3.9 Репозиторий

```
https://repo…/qxd/<channel>/<isa>/
    snapshot                    # указатель: "2026-12-14.3"
    snapshot.sig
    index-2026-12-14.3          # все метаданные пакетов снимка (текст, затем zstd)
    index-2026-12-14.3.sig      # подпись Ed25519 (ключ подписи заверен офлайн-корневым ключом)
    pkgs/<id>.qpkg              # адресация по содержимому: зеркала просто копируют файлы
    deltas/<from>-<to>.zstpatch # zstd --patch-from: дельты для больших пакетов и медленного интернета
```

- **Каналы:** `bleeding` (сразу после сборки), `testing` (прошёл lint, тесты пакета и
  загрузку в QEMU), `stable` (прошёл тесты профилей DE/WM и выдержку 72 ч без регрессий;
  исправления безопасности — сразу).
- **Уровни ISA:** `x86-64` (база, старые ноутбуки, Core 2) и `x86-64-v3` (AVX2, Haswell+/Zen).
  Индекс v3 содержит v3-сборки пакетов, где они дают выигрыш, а для остальных ссылается на
  базовые. Установщик выбирает уровень по флагам CPU.
- **Подписи:** индекс и указатель снимка подписаны Ed25519 (`openssl pkeyutl`, без
  дополнительных зависимостей). Каждый `.qpkg` проверяется по sha256 из подписанного индекса.

### 3.10 Сборка мусора и место

`rover gc`: оставить `[system].generations_keep` (по умолчанию 10) + `current` + `booted`;
удалить остальные поколения; удалить из хранилища пакеты, на которые не ссылается ни одно
поколение; удалить ядра на ESP, на которые не ссылается ни одно поколение. Стоимость поколения
на диске — только метаданные каталогов (десятки МБ). Данные общих пакетов хранятся один раз.

---

## 4. Сборочная система и конвейер

### 4.1 Рецепт `QBUILD`

Рецепт — shell-файл для сопровождающих: декларативные переменные, а функции — только там, где
нужно отличиться от стиля сборки. Пользовательский конфиг (`system.toml`), наоборот, — данные
без кода. Полный пример: `recipes/zstd/QBUILD`.

```sh
name=zstd
version=1.5.7
rev=1
summary="Zstandard - fast real-time compression algorithm"
license="BSD-3-Clause OR GPL-2.0-only"
url="https://facebook.github.io/zstd/"
source="https://github.com/facebook/zstd/releases/download/v$version/zstd-$version.tar.gz"
sha256="eb33e51f49a15e023950cd7825ca74a4a2b43db8354825ac24fc1b7ee09e6fa3"

build_style=meson               # gnu | cmake | meson | make | python | custom
meson_dir=build/meson
configure_args="-Dbin_programs=true -Dzlib=enabled -Dlzma=enabled -Dlz4=enabled"
makedepends="meson ninja pkgconf zlib-dev xz-dev lz4-dev"

options="+lto +pgo"             # опции (аналог USE): + включено по умолчанию
isa_variants="x86-64 x86-64-v3"

pgo_train() {                   # обучающая нагрузка для PGO
    ./programs/zstd -b1e19 -i1 "$srcdir"/lib
}
```

Разбиение на подпакеты делает **политика** автоматически: `libzstd1` (файлы `*.so.N` по
SONAME), `zstd-dev` (заголовки, `.pc`, `.so`-симлинки), `zstd-doc`, основной `zstd`
(программы). Рецепт перечисляет файлы вручную только при исключениях.

### 4.2 Флаги, ISA, LTO, PGO, BOLT

- База: `-O2 -pipe -fstack-protector-strong -fstack-clash-protection -D_FORTIFY_SOURCE=3
  -fPIE -fno-semantic-interposition` и `-Wl,-O1,--as-needed,-z,relro,-z,now,--icf=safe`.
  `-fno-semantic-interposition` даёт заметный выигрыш разделяемым библиотекам и Python.
- ISA: `-march=x86-64 -mtune=generic` или `-march=x86-64-v3 -mtune=generic`.
- `+lto` → `-flto=thin`, `-fuse-ld=lld`, кеш ThinLTO. Чёрный список пакетов, где LTO ломает
  сборку, ведётся в политике.
- `+pgo` → два прохода: `-fprofile-generate`, затем `pgo_train`, затем
  `llvm-profdata merge`, затем `-fprofile-use`. Применяется к горячим пакетам: clang, python,
  zstd, sqlite, mesa (шейдерный компилятор), ffmpeg.
- BOLT (`llvm-bolt`) — пост-линковочная оптимизация больших бинарников (clang, python) по
  профилю.
- Ядро: `LLVM=1`, ThinLTO, kCFI. На этапе 3 — AutoFDO/Propeller по профилям с эталонного
  железа (поддерживаются ядром с clang).

### 4.3 Политика пакетирования (Debian-уровень, проверяется `rover lint`)

1. В пакете только `usr/`. Нет `/usr/local`, `.la`, RPATH (кроме `$ORIGIN`), setuid (вместо
   него `caps=` в meta), world-writable файлов, выходов генерационных триггеров.
2. Библиотека с SONAME `libfoo.so.N` лежит в пакете `libfooN`. Старый и новый soname
   сосуществуют во время перехода.
3. Все `NEEDED` разрешаются внутри снимка; заголовки — только в `-dev`.
4. Конфиги по умолчанию — в `/usr/share`. Для `/etc` — только `etc-defaults`.
5. Сервисы — только в `/usr/share/qxd/sv/<name>/` по единому шаблону: `run`, `finish`,
   `check`, `log/run`, `conf`, `depends`, `restart`.
6. Воспроизводимость: `SOURCE_DATE_EPOCH`, `-ffile-prefix-map`, `TZ=UTC`,
   `LC_ALL=C.UTF-8`, фиксированный umask, сборка без сети.
7. ABI-переходы: если меняется SONAME, ферма пересобирает все обратные зависимости, и снимок
   не продвигается в `testing`, пока они не собраны. Для C++ библиотек (Qt, KDE Frameworks)
   изменения ABI отслеживаются через `abidiff`.

### 4.4 Gentoo-режим для профи

```toml
[build]
enable = true                 # ставит @devel (clang, lld, cmake, meson…) — только по желанию
cflags_extra = "-march=native"
lto = "thin"
rebuild = ["mesa", "ffmpeg"]  # эти пакеты собирать локально вместо бинарных

[build.options.ffmpeg]
enable  = ["vaapi", "vulkan", "dav1d"]
disable = ["doc"]
```

Локальная сборка идёт в том же чистом build-root (из бинарного репозитория), с теми же
рецептами, и даёт пакет с **другим** store-id. Поколение просто ссылается на него. Сломалось —
`rover rollback`. Пересборка никогда не портит систему на месте.

### 4.5 Сборочная ферма и CI

```
 watcher ──► planner ──► builders ──► checker ──► test-lab ──► signer ──► publisher
 (новые      (DAG,        (эфемерные    (lint,      (QEMU:        (офлайн-    (снимок →
  версии     обратные     chroot без    репро-      загрузка,     ключ,       зеркала,
  апстрима)  зависимости) сети,         дукция,     установка,    подпись     дельты)
             soname-      clang)        abidiff)    профили DE)   индекса)
             переходы)
```

- **watcher:** у каждого рецепта есть `update_check` (GitHub releases/tags, листинг FTP,
  регулярное выражение). Найдена новая версия → автоматический коммит в ветку `bump/<pkg>`.
- **planner:** граф по `makedepends` и `so:`. Изменение SONAME автоматически ставит в очередь
  обратные зависимости.
- **builders:** чистый build-root из снимка, `bwrap`/`unshare` без сети, сборка от
  непривилегированного пользователя.
- **checker:** `rover lint`, сравнение двух независимых сборок (воспроизводимость), `abidiff`
  для библиотек.
- **test-lab:** QEMU — загрузка ядра, установка через `qxd-install --plan` без участия
  человека, вход в каждый профиль DE/WM через greetd-autologin, скриншот и проверка процессов
  (композитор, pipewire, portal, звук через `pw-cat` в null-sink).
- **signer:** отдельная машина. Подписывает только индекс, причём после всех гейтов.
- **Старт:** GitHub Actions (сборка изменённых рецептов) + один self-hosted runner для тяжёлых
  пакетов (LLVM, ядро, Mesa, Qt, браузеры).

---

## 5. Ядро, runit и графический стек

### 5.1 Ядро: источник и ветки

- `linux` — последний стабильный mainline (сейчас 7.3.y). Переход на новую ветку — с выпуском
  `.2/.3` stable, после прохождения test-lab.
- `linux-lts` — LTS-ветка с теми же фрагментами конфига. Ставится как запасное ядро
  автоматически: в меню всегда есть ядро другой ветки.
- Только апстрим, без сторонних патчсетов. Отклик достигается конфигурацией и sched_ext, а не
  форками планировщика.

### 5.2 Конфиг с нуля

Не defconfig и не чужой `.config`. Схема (`kernel/`):

```
kernel/config/00-base.config         # 64-bit, модули (zstd), printk, initramfs (опционально), EFI stub
kernel/config/10-cpu.config          # SMP, microcode, intel/amd pstate, мелкие ядра, NUMA выкл.
kernel/config/20-latency.config      # PREEMPT_DYNAMIC (full), HZ_1000, NO_HZ_IDLE, sched_ext, autogroup
kernel/config/25-memory.config       # MGLRU, zram (zstd), zswap, THP madvise, PSI, KSM
kernel/config/30-block.config        # NVMe/AHCI/virtio встроенные, mq-deadline + BFQ, dm-crypt
kernel/config/35-fs.config           # ext4/btrfs/xfs/vfat/exfat/ntfs3/f2fs/squashfs/overlayfs/fuse
kernel/config/40-net.config          # IPv4/6, nftables, WireGuard, BBR+fq, bridge/veth/tun
kernel/config/45-wireless.config     # cfg80211/mac80211, iwlwifi, ath9k–12k, rtw88/89, mt76, brcm
kernel/config/50-bluetooth.config
kernel/config/55-gpu.config          # DRM/KMS, simpledrm, i915, xe, amdgpu (+SI/CIK), radeon, nouveau, virtio
kernel/config/60-sound.config        # HDA, SOF, USB audio, HDMI
kernel/config/65-input.config        # evdev, HID, i2c-hid, тачпады, ноутбучные platform-драйверы
kernel/config/70-usb.config          # xHCI/EHCI/OHCI, Thunderbolt/USB4, typec
kernel/config/75-media.config        # UVC-камеры, V4L2
kernel/config/80-virt.config         # KVM host, VFIO, vhost, virtio guest, 9p/virtiofs
kernel/config/85-security.config     # kCFI, усиление, Landlock, Yama, BPF LSM, подпись модулей
kernel/config/90-sandbox.config      # namespaces, cgroup v2, seccomp, bpf — для Flatpak/bwrap/контейнеров
kernel/config/99-off.config          # явное отключение отладки и легаси
```

Генерация (`kernel/build.sh`): `merge-config.sh` сливает фрагменты — символ, заданный в двух
фрагментах, ошибка, решает ровно один файл; затем
`make LLVM=1 KCONFIG_ALLCONFIG=<слияние> allnoconfig`. Всё, что не указано, — `n`. Затем
`kernel/verify-config.sh` проверяет, что **каждый** запрошенный символ получил запрошенное
значение. Kconfig молча отбрасывает опции с неудовлетворёнными зависимостями, поэтому любое
расхождение — ошибка, и скрипт объясняет её: где символ определён, внутри каких `if` лежит и от
чего зависит. Так конфиг остаётся «вычищенным»: в ядре ровно то, что записано во фрагментах.

У `allnoconfig` есть обратная сторона: он выключает и опции с `default y`, о которых никто не
думал. Две защиты от этого:

- выключенная защита от уязвимостей CPU (`MITIGATION_*`), не названная во фрагменте, —
  ошибка `verify-config.sh`: новая защита из свежего релиза не потеряется молча (в 7.3 их 24,
  и `allnoconfig` выключил бы все);
- `kernel/compare-defaults.sh` сравнивает конфиг с `make alldefconfig` и печатает опции,
  которые апстрим включает, а мы выключили, не приняв решения. Для 7.3.9 по каждой принято
  решение (включена во фрагменте или выключена с причиной в `99-off.config`), список пуст. Так
  нашлись `ACPI_EC` (батарея и крышка ноутбуков), `DMIID` (по нему hwdb и libinput узнают
  модель), `SYSCALL_USER_DISPATCH` (Wine/Proton), `VMAP_STACK`, `SECURITYFS` (без него не
  стартует lockdown — видно в журнале загрузки).

Проверено на Linux 7.3.9 (git-тег из зеркала стабильной ветки, см. `bootstrap/sources`): 2023
символа, сборка `bzImage` stage-1 clang 23.1.7 с ThinLTO и kCFI — 10,5 мин на 4 ядрах, без
предупреждений компилятора. `kernel/tests/smoke.sh` грузит ядро в QEMU (TCG, без KVM) с
initramfs из одного поколения: до `qxd-boot` как PID 1 — 1,3 с, проверки (поколение, `/qxd`
только для чтения, счётчик попыток, BTF, sched_ext, Landlock, Yama, чистый журнал) и
выключение — 1,4 с.

### 5.3 Встроенное и модули: загрузка без initramfs

- **`=y` (путь загрузки):** CPU/чипсет, NVMe, AHCI, virtio-blk/pci, ext4, btrfs, xfs, vfat
  (ESP), USB HID + xHCI (клавиатура для пароля LUKS), simpledrm/efifb (картинка с первой
  миллисекунды).
- **`=m` (всё остальное):** GPU, Wi-Fi, BT, звук, камеры. Их грузит udev при холодном старте
  параллельно, пока стартуют сервисы.
- **initramfs не нужен** для незашифрованного корня — минус 0,3–1 с загрузки. Для LUKS2,
  RAID и сетевого корня `qxd-mkinitramfs` собирает образ ≈ 1–2 МБ: статический `qxd-initrd`
  (musl, C) + cryptsetup. Busybox не используется. Микрокод CPU грузится отдельным
  несжатым cpio через загрузчик.
- Образ ядра сжат zstd (`KERNEL_ZSTD`), модули тоже (`MODULE_COMPRESS_ZSTD`).

### 5.4 Отклик

`PREEMPT_DYNAMIC` с режимом `full` по умолчанию (`preempt=lazy` переключает без пересборки;
режимов `none`/`voluntary` на x86 с Linux 7.x больше нет), `HZ_1000`, `NO_HZ_IDLE` (экономия батареи), `HIGH_RES_TIMERS`,
`SCHED_AUTOGROUP`. Планировщик EEVDF плюс `SCHED_CLASS_EXT`: профиль «игры/низкая задержка»
включает BPF-планировщик (scx_lavd или scx_bpfland) сервисом runit без перезагрузки и без
форка ядра. Ввод-вывод: `none` для NVMe, `mq-deadline` для SATA SSD, `BFQ` для HDD (старые
ноутбуки!) — назначается правилом udev по `queue/rotational`. CPUfreq: `schedutil` или
`amd-pstate`/`intel_pstate` в активном режиме с EPP.

### 5.5 Память на слабом железе

- zram на `zstd`, по умолчанию 50 % RAM, не больше 8 ГиБ (`storage.zram_size`); приоритет
  выше любого swap (сервис `zram`).
- sysctl (rover пишет `/etc/sysctl.d/10-qxd-memory.conf` в каждое поколение):
  `vm.swappiness=180` (своп в RAM дешевле вытеснения кеша), `vm.page-cluster=0` (у zram нет
  смысла в readahead), `vm.watermark_boost_factor=0`, `vm.watermark_scale_factor=125`.
- MGLRU включён, `min_ttl_ms=1000` (ставит стадия 1 runit) — защита рабочего набора от
  трэшинга.
- `earlyoom` (≈ 1 МБ RSS): убивает пожирателя памяти до того, как система встанет колом.
- `/tmp` — tmpfs с ограничением 25 % RAM.
- Бюджет фоновой памяти: консольная база < 60 МБ занятой RAM после загрузки; XFCE/LXQt
  < 350 МБ; Plasma ≈ 600–800 МБ.

### 5.6 runit

- **Stage 1** (`/etc/runit/1` → `/usr/lib/qxd/runit/1`): минимум последовательной работы.
  Смонтировать `proc`, `sys`, `devpts`, `shm`, `cgroup2`, `efivarfs` (`/dev`, `/proc`, `/run`
  уже смонтировал `qxd-boot`); `modules-load.d`; `fsck -A -R` и `mount -a` (корень ядро
  монтирует сразу на запись: `rw` в командной строке); swap-файл; `rover recover`, затем
  `rover activate`; hostname, `sysctl.d` (с правилами перекрытия `/etc` над `/usr/lib`),
  раскладка консоли, seed энтропии, `lo`. Ни одна ошибка не останавливает загрузку: она
  выводится, загрузка продолжается. Цель — меньше 300 мс.
- **Stage 2:** `runsvdir -P /var/service`. Все сервисы стартуют **параллельно**. Зависимость
  выражается в `run` через общий помощник: `qxd-sv-wait dbus elogind` (`sv check` с
  таймаутом), иначе `exit 1` и повтор через 1 с. Холодный старт udev (`udevadm trigger`)
  — отдельный одноразовый сервис `udev-coldplug`, который не блокирует getty.
- **Stage 3:** `sv force-stop` всех сервисов (10 с), сохранение seed, `swapoff -a`,
  `umount -a -r`, корень только для чтения, `sync`. Ctrl-Alt-Del — чистая перезагрузка.
- `/etc/runit/stopit` и `/etc/runit/reboot` — ссылки в `/run/runit/`: runit пишет туда, а `/etc`
  остаётся управляемым rover.
- **Логи:** `svlogd` с ротацией по размеру (`s1000000 n5`) — мало записей на диск. Сервис
  `socklog` — syslog для программ, которым он нужен.
- **Пользовательские сервисы:** turnstile с бэкендом runit (PAM-модуль `pam_turnstile`).
  При первом входе пользователя он поднимает `runsvdir ~/.local/share/qxd/sv` и
  сессионную шину dbus по стабильному адресу `$XDG_RUNTIME_DIR/bus`. Через него запускаются
  pipewire, wireplumber, pipewire-pulse. При последнем выходе всё останавливается.

### 5.7 Сеансовый стек без systemd

```
ядро: DRM/KMS · evdev · ALSA · rfkill · power_supply
 └─ eudev (+hwdb, правила; uaccess-помощник elogind ставит ACL на устройства активной сессии)
     └─ elogind (API logind: сеансы, места, TakeDevice, сон/гибернация, ингибиторы, крышка, XDG_RUNTIME_DIR)
        seatd — альтернатива для минимальных установок с одним WM (libseat умеет и logind, и seatd)
         └─ dbus (системная шина) ─ polkit (duktape) ─ NetworkManager(+iwd) ─ bluez ─ upower ─ udisks2
             └─ PAM: pam_elogind, pam_turnstile, pam_env, pam_limits
                 └─ greetd + regreet (GTK4, в киоске cage) — один дисплей-менеджер для всех DE/WM
                     └─ qxd-session <desktop>: окружение XDG_*, dbus-update-activation-environment,
                        пользовательские сервисы, затем exec Exec= из .desktop сессии
                         └─ PipeWire + WirePlumber + pipewire-pulse/alsa/jack (RT через pam_limits)
                         └─ xdg-desktop-portal + бэкенд профиля (kde | gnome | gtk | wlr | hyprland | lxqt | xapp)
                         └─ polkit-агент, keyring (kwallet | gnome-keyring), локер экрана профиля
```

`qxd-session` — единая точка запуска: Wayland-сессии из `/usr/share/wayland-sessions`,
X11-сессии из `/usr/share/xsessions`. Он выставляет `XDG_CURRENT_DESKTOP`,
`XDG_SESSION_TYPE`, `XDG_SESSION_DESKTOP`, импортирует окружение в D-Bus-активацию (без этого
не работают порталы) и проверяет, что пользовательские сервисы запущены. Проблемы «звук не
работает» и «портал не стартовал» решаются здесь один раз для всех DE и WM.

Права на устройства: основной механизм — ACL uaccess от elogind. Резервный — группы `video`,
`render`, `input`, `audio` у первого пользователя (для WM без elogind на seatd).

### 5.8 Графика и видео

- **Mesa** (собрана clang, LLVM той же версии, что и система): Gallium — iris (Intel Gen8+),
  crocus (Gen4–7.5), i915 (Gen3), radeonsi, r600, r300, nouveau, zink, llvmpipe, virgl, svga.
  Vulkan — anv (Gen9+), hasvk (Gen7/8), radv, nvk, lavapipe, venus.
- **Видео:** VA-API через Mesa (radeonsi, r600, nouveau), intel-media-driver (Broadwell+),
  libva-intel-driver (старые Intel), Vulkan Video. ffmpeg собран с vaapi и vulkan; mpv,
  Firefox и Chromium в профилях настроены на аппаратное декодирование.
- **Старый AMD:** для GCN 1.0/1.1 (SI/CIK) — amdgpu с `si_support`/`cik_support`: это даёт
  RADV и Vulkan даже на Radeon HD 7000. Pre-GCN — radeon.
- **Xorg** работает без root через elogind. **XWayland** — для X11-приложений в
  Wayland-сессиях.
- Wayland: libwayland, wayland-protocols, wlroots (нужные версии параллельно, по soname),
  libinput, libxkbcommon, libdisplay-info.

### 5.9 Матрица DE/WM

| Окружение | Сессия | Требует | Статус |
|---|---|---|---|
| KDE Plasma 6 | Wayland/X11 | elogind, polkit, kwallet, portal-kde | ✅ startplasma без systemd поддерживается апстримом |
| GNOME | Wayland | elogind, gnome-session **с нашим слоем совместимости** | ⚠ риск: см. §1. Варианты: (а) `qxd-gsession` — шим, реализующий нужное gnome-session подмножество D-Bus API `org.freedesktop.systemd1` (запуск `.target`/`.service` сессии как runit user-сервисов); (б) отложить GNOME до готовности (а). В stable не выпускается без 100 % прохода test-lab |
| XFCE | X11 (Wayland — эксперимент.) | elogind (выключение и сон через logind) | ✅ |
| LXQt | X11/Wayland (labwc) | elogind | ✅ |
| Cinnamon | X11 | elogind | ✅ |
| MATE | X11 | elogind | ✅ |
| Budgie | Wayland (labwc) | elogind | ✅ |
| Hyprland, niri, sway, labwc | Wayland | libseat (elogind или seatd) | ✅ пресеты: панель, лаунчер, уведомления, локер, порталы |
| i3, bspwm, dwm, Openbox | X11 | Xorg через elogind | ✅ пресеты + xss-lock + i3lock |

Каждая строка матрицы — отдельный сценарий test-lab на каждом снимке репозитория.
«Работает» означает измеренный факт: сессия запустилась, звук идёт, портал отвечает,
локер блокирует, сон и пробуждение проходят.

### 5.10 Безопасность без потери скорости

- **Ядро:** kCFI (clang), `STACKPROTECTOR_STRONG`, `INIT_STACK_ALL_ZERO`, KASLR,
  `SLAB_FREELIST_HARDENED`, `HARDENED_USERCOPY`, `STRICT_KERNEL_RWX`, LSM
  `landlock,lockdown,yama,bpf`, модули подписаны ключом фермы и подпись обязательна
  (`MODULE_SIG_FORCE`). Пользователю нечем собирать модули, так что принудительная подпись
  ничего у него не отнимает.
- **Userspace:** PIE, RELRO/BIND_NOW, `_FORTIFY_SOURCE=3`, `-fstack-clash-protection`.
  `-ftrivial-auto-var-init=zero` — для sudo, shadow, openssh, polkit.
- **Неизменяемый `/usr`**, нет setuid в хранилище (§2.4), `doas` по умолчанию вместо sudo
  (меньше поверхность атаки).
- **Песочницы:** сторонние GUI-приложения — Flatpak (bubblewrap + порталы). Системные
  сервисы — `chpst -u` (отдельный пользователь) плюс Landlock-обёртка `qxd-sandbox` с
  декларацией путей в каталоге сервиса.
- **Сеть:** nftables по умолчанию запрещает входящие.

---

## 6. Декларативный конфиг `/etc/qxd/system.toml`

Это единственный источник истины. `rover install firefox` — просто удобная команда:
она дописывает `firefox` в `[packages].install` и выполняет `rover switch`. Состояние,
описанное только в чьей-то памяти, не существует.

```toml
[system]
hostname = "mars"
timezone = "Europe/Moscow"
locale = "ru_RU.UTF-8"
keymap = "ru"
console_font = "cyr-sun16"         # по умолчанию для кириллических локалей
kernel = "linux"                   # linux | linux-lts
kernel_cmdline = ["quiet", "loglevel=3"]
channel = "stable"                 # stable | testing | bleeding
isa = "x86-64-v3"                  # x86-64 | x86-64-v3 (заполняет установщик)
generations_keep = 10

[boot]
loader = "limine"
timeout = 1
auto_rollback = true

[storage]
filesystem = "btrfs"
snapshots = true                   # Btrfs-снимки /etc и /var перед каждым switch
zram_size = "50%"
zram_algorithm = "zstd"

[hardware]                         # заполняет qxd-install по результатам опроса железа
gpu = ["intel"]                    # → mesa iris/anv + intel-media-driver
firmware = ["intel-wifi", "intel-bt"]
microcode = "intel"
bluetooth = true

[desktop]
profile = "plasma"                 # plasma|gnome|xfce|lxqt|cinnamon|mate|budgie|hyprland|niri|sway|labwc|i3|bspwm|dwm|openbox|none
display_manager = "greetd"
autologin = ""

[services]
enable = ["chronyd"]               # к сервисам профиля
disable = []

[packages]
install = ["firefox", "mpv", "htop"]
remove = []                        # исключить пакеты профиля

[users.alex]
full_name = "Alex"
groups = ["wheel", "audio", "video", "input", "network"]
shell = "/bin/bash"

[repo]
url = ["https://repo.example/qxd"] # адрес фермы
keys = ["/usr/share/qxd/keys/qxd-2026.pub"]
snapshot = ""                      # пусто = последний; иначе зафиксированный снимок
```

Вычисление: профиль (`/usr/share/qxd/profiles/<p>.toml` из пакета `qxd-profiles` текущего
снимка — профили версионируются вместе с пакетами, как модули NixOS) + пакеты по железу
(таблица в `qxd-profiles`) + `[packages]` + пакеты сервисов → мир → замыкание.
Схема строгая: неизвестный ключ или неверный тип — ошибка `rover check`, а не молчаливое
игнорирование.

---

## 7. Live-носитель и qxd-install

### 7.1 Один носитель, два поколения, один репозиторий

```
qxd-live.iso      ISO 9660, гибрид: DVD и флешка (dd), BIOS и UEFI
├── boot/vmlinuz            ядро из пакета linux поколения 2
├── boot/live.img           initramfs: qxd-live-init (статический C) + модули для поиска носителя
├── boot/limine/            limine.conf, limine-bios*.bin/.sys, limine-uefi-cd.bin, wallpaper.png
├── EFI/BOOT/BOOTX64.EFI
├── qxd/live.sfs            squashfs всего /qxd: store + gens/1 (Base) + gens/2 (Desktop)
└── repo/index, index.sig   подписанный индекс того же снимка репозитория (+ pkgs/ с --pkgs)
```

Носитель собирает `live/mklive.sh`, и собирает тем же `rover switch`, что и любую систему:
в пустом корне строится поколение 1 из `live/base.toml`, затем поколение 2 из
`live/desktop.toml`. Оба берутся из **одного снимка одного репозитория**; общие пакеты
лежат в хранилище один раз (поколения — фермы жёстких ссылок). «Base-ISO» и «Desktop-ISO» —
не два разных образа, а два поколения внутри одного; выбор между ними делает меню
загрузчика (`qxd.gen=1|2`), как выбор поколения на установленной системе.

| Поколение | Конфиг | Что внутри |
|---|---|---|
| 1 Base («Собери сам») | `live/base.toml` | профиль `minimal`: ядро, runit, rover, dhcpcd, iwd, openssh; инструменты установки (limine, mkfs.*, cryptsetup, dialog) |
| 2 Desktop («Готовая система») | `live/desktop.toml` | профиль `xfce` (лёгкий, работает с флешки в 2 ГиБ ОЗУ): сеть и Wi-Fi (NetworkManager), PipeWire, все свободные драйверы GPU и прошивки Wi-Fi, Firefox, LibreOffice, mpv, GParted; те же инструменты |

Пакет `qxd-live` (`live/QBUILD`) есть только в live-конфигах: `qxd-live-init`, doas без
пароля для пользователя `live`, приветствие с подсказками и значок «Установить Qxd Linux» на
рабочем столе. Установщик исключает его из устанавливаемой системы. Автологин — обычная
настройка `[desktop] autologin = "live"`: с greetd это `initial_session` (сразу рабочий
стол), без дисплей-менеджера — вход на tty1 (`/etc/qxd/autologin`).

### 7.2 Меню загрузчика

![Меню Limine live-носителя (QEMU, BIOS)](img/live-menu.png)

```
 Qxd Linux live                                        (оранжевая строка, фон с логотипом)
   Qxd Linux - Desktop (ready system, install in one click)   qxd.gen=2 quiet     ← по умолчанию, 10 с
   Qxd Linux - Base (console, build it yourself)              qxd.gen=1
   Advanced options
     Desktop - safe graphics (nomodeset)                      чёрный экран → framebuffer прошивки
     Desktop - copy to RAM (the medium can be removed)        qxd.toram
     Base - copy to RAM (the medium can be removed)           qxd.toram
     Base - serial console (ttyS0, 115200)                    серверы, платы без экрана
     Rescue shell (Base, before any service starts)           qxd.rescue: root-shell до сервисов
```

Пункты меню написаны по-английски: встроенный шрифт Limine содержит только символы кодовой
страницы 437, кириллицы в нём нет. Подсказка (`comment:`) под выбранным пунктом объясняет
его одной фразой. Сама система — live-сессия и установщик — по умолчанию говорит по-русски,
шрифт консоли с кириллицей (`cyr-sun16`) ставится для русской локали автоматически.

Каждый путь в `limine.conf` записан с хэшем BLAKE2b (`path: boot():/boot/vmlinuz#…`):
Limine откажется загружать подменённое ядро, initramfs или фон.

### 7.3 Как загружается live-система

```
Limine → vmlinuz + live.img
  qxd-live-init (PID 1):
    /dev /proc /sys /run → модули из initramfs: cdrom sr_mod isofs squashfs (+xz_dec) overlay
       usb-storage uas virtio_scsi — сжатые zstd, с подписью, порядок по depends= из .modinfo
    → ждёт устройство с меткой ISO 9660 из qxd.live= (DVD, флешка, virtio; пустые приводы
       не читает); через qxd.live.wait= секунд пишет на двух языках, чего ждёт, и ждёт дальше
    → [qxd.toram: live.sfs и индекс репозитория в RAM, носитель отпускается]
    → live.sfs на loop-устройстве → корень = tmpfs, /qxd = overlay(squashfs + tmpfs)
    → /etc/qxd/system.toml = gens/N/config.toml, ключи репозитория → /etc/qxd/keys
    → перенос /dev /proc /sys /run, initramfs освобождается, смена корня
  qxd-boot: qxd.gen=N → /run/qxd/booted, /qxd только для чтения     (как на установленной)
  runit stage 1: rover activate → /etc, пользователь live, сервисы поколения N
  stage 2: Desktop — greetd сразу входит пользователем live; Base — автологин на tty1
```

С момента запуска qxd-boot live-система ничем не отличается от установленной. Из образа
исключено состояние активации (`state/activated`, `etc-managed`, `services-managed`, `boot`)
и кэш загрузок, поэтому `rover activate` честно применяет поколение при каждой загрузке.
`rover install` в live-сессии тоже работает: пакеты ставятся в RAM (верхний слой overlay).

### 7.4 Архитектура qxd-install: два сценария, один движок

```
                              qxd-install
                   (старт: по умолчанию тот путь, который загружен)
        ┌──────────────────────────┼─────────────────────────────┐
  1 Готовая система          2 Собери сам (Base)             3 Вручную
  (Desktop live)             (Base live)                     qxd-install --guide:
  1/3 диск                   меню как у void-installer,      8 шагов командной строки
  2/3 имя и пароль           пункты в любом порядке:         (sfdisk, mkfs, mount,
      (логин — транслитом)   раскладка, сеть, источник,      qxd-genfstab, rover switch,
  3/3 «Установить»           имя ПК, язык, пояс, пароль      qxd-chroot) — то же, что
      [шифрование, другой    root, пользователь, диск и      делают 1 и 2
       рабочий стол, диск]   разделы, ФС и swap, LUKS2,
                             ядро/канал/ISA, DE (необяз.),
                             пакеты, сервисы → Install →
                             Chroot в новую систему → Finish
        └──────────────────────────┬─────────────────────────────┘
                       план (plan.toml): qxd-install --plan plan.toml --yes
                                   │   — то же без вопросов (test-lab, массовые установки)
            lib/plan.sh: проверка плана → system.toml новой системы
            lib/steps.sh: preflight → разметка → LUKS2 → ФС/подтома → mount →
                          fstab/crypttab → rover --root /mnt switch → пароли →
                          Limine (BIOS+UEFI) → снимок → журнал → umount
                                   │
     источник пакетов: носитель — rover --seed /qxd/store --repo-url file:///run/qxd/live/medium/repo
                       (копии из хранилища live-сессии, каждая сверяется с подписанным индексом)
                       сеть — зеркало из [repo] (свежий снимок)
```

Сценарии различаются только планом, а не кодом:

| | 1 Готовая система | 2 Собери сам |
|---|---|---|
| Пакеты | профиль и пакеты Desktop-поколения (`qxd-live` исключён) | профиль `minimal` или выбранный |
| Диск | весь диск, Btrfs с подтомами и снимком `install` | весь диск или готовые разделы, ext4/Btrfs/XFS |
| Пользователь | имя и пароль (wheel, doas), root заблокирован | пароль root и/или пользователь |
| После установки | перезагрузка в готовый рабочий стол | `Chroot`: `rover install sway foot`, правка `system.toml`, `rover switch` |

Ключевое решение: **установка — это первый `rover switch`** в пустой корень `/mnt`. Тот же
код, что и обновления, поэтому установщик не может разойтись с менеджером пакетов. Диски
размечает установщик, а всё остальное (пакеты, `/etc`, сервисы, меню загрузчика) создаёт
`rover`. «Копирование готового образа» в первом сценарии устроено так же: те же записи
хранилища копируются из live-сессии (`--seed`, `cp --reflink`), а не rsync всего корня.
Поэтому в установленную систему не попадает ничего от live-сессии (пользователь `live`,
автологин, doas без пароля), и каждый файл сверяется с подписанным индексом.

Каждый шаг — функция `step_<name>`, которая:
1. проверяет предусловия,
2. выполняет команды через `run` (в режиме dry-run печатает их),
3. регистрирует обратное действие через `on_rollback` (размонтировать, закрыть LUKS).

**Диск трогается последним из возможного.** Шаг `preflight` до любой записи выполняет
`rover switch --dry-run` в пустом временном корне: доступен ли репозиторий, подписан ли индекс
нашим ключом, разрешается ли каждый пакет и сервис. С источником «носитель» добавляется
`--offline`: если пакета нет ни в хранилище live-сессии, ни на носителе, об этом сказано до
записи на диск. Опечатка в списке пакетов или мёртвое зеркало стоят пользователю ноль байт.

При ошибке исполнитель откатывает стек и сохраняет журнал. Если диск к тому моменту уже был
стёрт, установщик говорит об этом прямо («/dev/X уже стёрт: прежние данные восстановить
нельзя»), а не только «ничего не изменено» от rover. Без `--yes` план проверяется, но диск не
трогается.

### 7.5 Профили DE/WM

Профиль — `profiles/<name>.toml` из пакета `qxd-profiles`: пакеты, системные и
пользовательские сервисы, дисплей-менеджер, переменные окружения, бэкенд портала,
polkit-агент, локер, keyring и **пресет конфигов** в `/usr/share/qxd/skel/<profile>/`.
Пресет копируется в `$HOME` при первом входе и никогда не перезаписывается обновлениями.
Пример — `profiles/hyprland.toml` в этом репозитории.

### 7.6 Шаги установки

```
probe → validate(plan, system.toml: rover check) → preflight (rover switch --dry-run) →
wipefs → sfdisk GPT: [1] BIOS boot 1 МиБ [2] ESP (FAT32) [3] root (LUKS2?) →
mkfs → (Btrfs: @ @home @var_log @var_cache @snapshots [@swap]) → mount →
swap-файл (zram+file) → /etc/fstab, /etc/crypttab → rover --root /mnt switch →
пароли (готовые SHA-512-хэши из плана в /etc/shadow; root заблокирован) →
initramfs при LUKS + rover boot → Limine (BOOTX64.EFI + efibootmgr | bios-install) →
Btrfs-снимок «install» (только чтение) → журнал в /var/log → umount → готово
```

Пароль нигде не хранится открытым текстом: TUI сразу превращает его в хэш
(`openssl passwd -6`), в плане лежит только хэш. Для сборки образов в CI на ядрах без vfat
есть `QI_ESP_MTOOLS=1`: ESP собирается в tmpfs и записывается в FAT через mtools.

Проверка (`installer/tests/run.sh`): опрос фальшивой машины, планы и dry-run, TUI с
записанными ответами (фальшивый `dialog`), оба сценария с **настоящим** `dialog` в
псевдотерминале (`tests/screens.py`, нужен модуль pyte; `tests/screens.sh КАТАЛОГ` сохраняет
снимки экранов) и **реальная установка** на образ диска через loop: Btrfs-подтома, снимок,
fstab с настоящими UUID (сверяется с `qxd-genfstab`), swap-файл со смещением в
`resume_offset`, меню и ядро внутри FAT-раздела, хэш пароля, `qxd-chroot`, отказ без `--yes`,
откат после ошибки, затем офлайн-установка Base из хранилища и индекса «носителя».

Live-носитель проверяет `live/tests/run.sh BZIMAGE MODDIR LIMINE_BIN`: mklive.sh собирает
образ из тестовых пакетов вокруг настоящего ядра с модулями, настоящего Limine и qxd-boot, а
QEMU загружает его 9 способами — Desktop и Base с SATA-DVD, `qxd.toram`, DVD на virtio-scsi,
флешка (usb-storage), без носителя (сообщение и ожидание, без чтения пустого привода), и
целиком через Limine: BIOS с DVD, BIOS с флешки, UEFI (OVMF). Вместо runit-init там
работает `live/tests/live-check.c`: печатает, что собрала загрузка, и выключает машину.
`SHOTS=КАТАЛОГ` добавляет снимки экрана меню (`live/tests/menu-shots.py`).

---

## 8. Бюджет загрузки (NVMe/SSD, без LUKS)

| Этап | Цель | Как |
|---|---|---|
| Limine | 0,1–0,3 с | `timeout: 0`, меню по Shift |
| Ядро | 0,5–0,9 с | zstd-образ, путь загрузки встроен, async probe, без initramfs |
| qxd-boot + runit stage 1 | 0,1–0,3 с | только монтирования и fsck-flag, всё остальное в stage 2 |
| runit stage 2 → greeter | 0,5–1,0 с | параллельный старт, coldplug в фоне, greetd ждёт только dbus+elogind |
| Вход → рабочий стол | 0,5–1,5 с | WM/Openbox/XFCE быстрее, Plasma медленнее |

Цель — 2–4 с до экрана входа на SSD. На HDD старого ноутбука упор в диск: 8–15 с
(помогают BFQ и отсутствие лишних сервисов).

---

## 9. Дорожная карта

| Этап | Результат | Критерий готовности |
|---|---|---|
| 0 | Прототип `rover` (хранилище, поколения, откат, подписи) и `qxd-install` (план, разметка, dry-run) | тесты `tests/` проходят на хосте и на loop-устройстве |
| 1 | S0–S1: кросс-тулчейн LLVM + musl | hello C/C++ собирается под цель и запускается через musl-загрузчик |
| 2 | S2: кросс-build-root, ядро 7.3 из фрагментов, загрузка в QEMU до runit | QEMU: консольная система, вход на tty1 (ядро и цепочка `qxd-boot` → поколение уже проверены в QEMU, см. 5.2) |
| 3 | S3: нативная пересборка базы через `rover build`, бинарный репозиторий, ISO с консольным установщиком | установка в QEMU по `plan.toml` без участия человека |
| 4 | Графический стек: Mesa, Xorg/Wayland, PipeWire, elogind, greetd; профили XFCE, sway, i3, Openbox | test-lab: сессии стартуют, звук идёт |
| 5 | Plasma, LXQt, Cinnamon, MATE, Budgie, Hyprland, niri; GUI-установщик | test-lab по всей матрице |
| 6 | Ферма: watcher, каналы, дельты, ISA v3, PGO/BOLT; GNOME через слой совместимости | ежедневные снимки stable |

---

## 10. Риски

| Риск | Влияние | Ответ |
|---|---|---|
| GNOME требует systemd --user | GNOME без шима не запустится | шим `qxd-gsession`; до готовности GNOME не входит в stable |
| NVIDIA proprietary несовместим с musl | владельцы старых NVIDIA (Maxwell/Pascal) получают nouveau без реклокинга | NVK/nouveau, Flatpak-расширение GL для приложений; честная пометка в установщике |
| Браузеры (Firefox, Chromium) на musl + clang | долгие сборки и патчи | Chromium и Firefox и так собираются clang; патчи для musl известны и поддерживаются сообществом; тяжёлые пакеты — на self-hosted runner |
| eudev развивается медленнее udev | старые hwdb/правила | регулярная синхронизация файлов данных hwdb.d и правил |
| Вычислительный бюджет фермы | свежесть пакетов | инкрементальные пересборки по графу, ccache/sccache, приоритет security |
| Сетевой доступ среды сборки к апстримам | сейчас закрыты musl.libc.org, ftp.gnu.org, cdn.kernel.org, smarden.org, sourceware.org | без них не скачиваются musl, GNU-утилиты, стабильные ядра и runit; LLVM и mainline-ядро берутся с GitHub |
