# Установка Bazar TM на сервер

Сервер: ваш текущий VPS с sstymmarket.click (Ubuntu, 512 МБ памяти + 1 ГБ подкачки).
Docker не нужен: всё ставится напрямую, так экономится память.

## Команда

Подключитесь к серверу (как в Termius) и выполните:

```bash
curl -fsSL https://raw.githubusercontent.com/atasmerdanow910-cloud/chess-sitw/ccr-d10ab0ac-yrj6qu/bazar-tm/deploy/install.sh -o bazar-install.sh
bash bazar-install.sh
```

Установка занимает 3–5 минут. По ходу она дважды спросит:

1. **«Напишите ДА»** — согласие выключить SystemMarket. До ответа ничего не меняется.
2. **Имя, телефон и пароль владельца** — с ними вы входите в приложение как владелец площадки.
   Пароль при вводе не виден, это нормально.

## Что сделает установщик

| Шаг | Что происходит |
|---|---|
| 1 | SystemMarket сохраняется в архив `/root/backups/systemmarket-ДАТА.tar.gz` и выключается. Его файлы остаются на месте. |
| 2 | Ставит PostgreSQL, nginx и Node.js 22. Включает подкачку, если её нет. |
| 3 | Создаёт базу `bazar` со случайным паролем. Настройки базы рассчитаны на маленький сервер. |
| 4 | Создаёт пользователя `bazar` и папки. Секретные ключи хранятся в `/etc/bazar-tm/env`, доступ только у root. |
| 5 | Скачивает готовый сервер и APK с GitHub. Сервер запускается как служба `bazar-tm` с защитой и лимитом памяти 320 МБ. |
| 6 | Каждый день делает копию базы в `/var/backups/bazar-tm` и хранит её 14 дней. |
| 7 | Настраивает nginx: `https://sstymmarket.click` — страница Bazar TM, `/api/v1` — сервер, `/bazar-tm.apk` — приложение. Админка VPN Python (`/admin`) и сайт `market.sstymmarket.click` работают как раньше. |
| 8 | Создаёт аккаунт владельца, если его ещё нет. |

## После установки

- Откройте `https://sstymmarket.click` на телефоне и скачайте приложение. Ссылки ведут на ваш сервер, а не на GitHub: так приложение можно скачать из Туркменистана.
- Войдите в приложение по телефону и паролю владельца.
- Профиль → **«Пригласить торговца»** → получите код. Чтобы проверить панель торговца:
  1. зарегистрируйтесь в приложении вторым номером;
  2. введите код в «Я торговец»;
  3. добавьте товары с фото.

## Обновление

Ту же команду `bash bazar-install.sh` можно запускать сколько угодно. Она скачает новую версию и перезапустит сервер.
База, фото, пароли и ключи сохраняются. Три последние версии сервера лежат в `/opt/bazar-tm/releases`.

## Если что-то не так

- Логи сервера: `journalctl -u bazar-tm -n 100 --no-pager`
- Перезапуск: `systemctl restart bazar-tm`
- Проверка: `curl -s http://127.0.0.1:3100/api/v1/health/ready` должно ответить `{"status":"ok","database":"ok"}`

## Вернуть SystemMarket (если передумаете)

```bash
rm -f /etc/nginx/sites-enabled/bazar-tm
ln -sf /etc/nginx/sites-available/systemmarket /etc/nginx/sites-enabled/systemmarket
systemctl enable --now systemmarket
systemctl reload nginx
```

Если файлы SystemMarket уже удалены, сначала распакуйте архив: `tar -xzf /root/backups/systemmarket-ДАТА.tar.gz -C /`.

## Удалить SystemMarket совсем

Это делается только вручную и после проверки, что архив на месте:

```bash
ls -lh /root/backups/systemmarket-*.tar.gz   # архив должен быть
rm -rf /opt/systemmarket /var/lib/systemmarket /var/www/systemmarket
```

**Важно:** не запускайте больше старый установщик `vpn-python.sh`. Вместе с VPN Python он снова поставит SystemMarket на sstymmarket.click.
