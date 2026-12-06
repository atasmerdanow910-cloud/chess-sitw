#!/usr/bin/env bash
# Bazar TM: установка и обновление на сервере Ubuntu (PostgreSQL + Node.js + nginx, без Docker).
#
# Запуск от root:
#   curl -fsSL https://raw.githubusercontent.com/atasmerdanow910-cloud/chess-sitw/ccr-d10ab0ac-yrj6qu/bazar-tm/deploy/install.sh -o bazar-install.sh
#   bash bazar-install.sh
#
# Что делает:
#   https://DOMAIN/            → страница Bazar TM со ссылкой на приложение
#   https://DOMAIN/api/v1/     → сервер Bazar TM
#   https://DOMAIN/bazar-tm.apk → приложение для Android
# Сайт VPN Python (market.DOMAIN и DOMAIN/admin) продолжает работать.
# SystemMarket на DOMAIN выключается (после вашего «ДА»); его данные сохраняются в архив.
#
# Повторный запуск безопасен: обновит сервер и приложение; база, фото, пароли и ключи сохраняются.
#
# Push-уведомления (Firebase): bash bazar-install.sh firebase — спросит два файла из консоли
# Firebase и обновит сервер. Как получить файлы — bazar-tm/docs/PUSH.md.
#
# Копии в облачном хранилище: bash bazar-install.sh backup — спросит данные хранилища (S3), покажет пароль
# шифрования и отправит первую копию. Восстановление на новом сервере: bash bazar-install.sh restore.
# Подробно — bazar-tm/docs/BACKUP.md.
set -euo pipefail
MODE="${1:-}"

DOMAIN="${DOMAIN:-sstymmarket.click}"
REPO="${REPO:-atasmerdanow910-cloud/chess-sitw}"
RELEASE="${RELEASE:-bazar-tm-test}"
DL="https://github.com/$REPO/releases/download/$RELEASE"
PORT=3100
APP=/opt/bazar-tm
DATA=/var/lib/bazar-tm
PUBLIC=$DATA/public
MEDIA=$DATA/media
# Файлы чатов (фото, видео, голосовые): nginx их не раздаёт, только сервер по временным ссылкам
CHAT_MEDIA=$DATA/chat-media
ETC=/etc/bazar-tm
FCM_KEY=$ETC/firebase-key.json
ENVF=$ETC/env
SITE=/etc/nginx/sites-available/bazar-tm
BACKUPS=/root/backups

say()  { printf '\n\033[1;36m▶ %s\033[0m\n' "$*"; }
ok()   { printf '\033[1;32m✔ %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m! %s\033[0m\n' "$*"; }
fail() { printf '\033[1;31m✘ %s\033[0m\n' "$*" >&2; exit 1; }
case "$MODE" in ""|firebase|backup|restore) ;; *) fail "Неизвестный режим: $MODE (можно: firebase, backup, restore)" ;; esac

[ "$(id -u)" -eq 0 ] || fail "Запустите от root"
[ "$(uname -m)" = "x86_64" ] || fail "Нужен сервер x86_64 (сейчас $(uname -m))"
command -v apt-get >/dev/null || fail "Нужна Ubuntu или Debian"
[ "$(df --output=avail -k / | tail -1)" -gt 1500000 ] || fail "На диске меньше 1,5 ГБ свободного места"
mkdir -p "$ETC" "$BACKUPS"
chmod 700 "$ETC" "$BACKUPS"

# ── 1. SystemMarket уступает место ────────────────────────────────────────────
if [ ! -f "$ETC/systemmarket-replaced" ] && { [ -e /etc/nginx/sites-enabled/systemmarket ] || systemctl is-enabled --quiet systemmarket 2>/dev/null; }; then
  say "1/8 SystemMarket"
  echo "На $DOMAIN сейчас работает SystemMarket. Bazar TM займёт этот адрес:"
  echo "  • SystemMarket будет выключен (сайт и его приложение перестанут открываться);"
  echo "  • все его данные (объявления, фото, чаты, база) сохранятся в архив в $BACKUPS;"
  echo "  • VPN Python (market.$DOMAIN и $DOMAIN/admin) продолжит работать."
  read -r -p "Напишите ДА, чтобы продолжить: " answer </dev/tty
  case "$answer" in ДА|да|Да|YES|yes|Yes) ;; *) fail "Отменено, ничего не изменено" ;; esac
  ARCHIVE="$BACKUPS/systemmarket-$(date +%Y%m%d-%H%M).tar.gz"
  paths=()
  for p in /opt/systemmarket /var/lib/systemmarket /var/www/systemmarket /etc/systemmarket.env \
           /etc/nginx/sites-available/systemmarket /etc/systemd/system/systemmarket.service; do
    [ -e "$p" ] && paths+=("$p")
  done
  [ "${#paths[@]}" -gt 0 ] || fail "Не нашёл файлов SystemMarket для архива"
  tar -czf "$ARCHIVE" "${paths[@]}" 2>/dev/null || fail "Не удалось сохранить архив SystemMarket, ничего не изменено"
  chmod 600 "$ARCHIVE"
  ok "Архив SystemMarket: $ARCHIVE ($(du -h "$ARCHIVE" | cut -f1))"
  systemctl disable --now systemmarket >/dev/null 2>&1 || true
  rm -f /etc/nginx/sites-enabled/systemmarket
  date -Is > "$ETC/systemmarket-replaced"
  ok "SystemMarket выключен (файлы остались на месте, вернуть: см. docs/DEPLOY.md)"
else
  say "1/8 SystemMarket уже выключен или не установлен"
fi

# ── 2. Пакеты ─────────────────────────────────────────────────────────────────
say "2/8 Пакеты: PostgreSQL, nginx, Node.js 22"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq postgresql nginx curl ca-certificates openssl >/dev/null
node_ok() { command -v node >/dev/null && node -e 'const [a,b]=process.versions.node.split(".").map(Number); process.exit(a>22||(a===22&&b>=12)?0:1)'; }
if ! node_ok; then
  curl -fsSL https://deb.nodesource.com/setup_22.x -o /tmp/nodesource_setup.sh
  bash /tmp/nodesource_setup.sh >/dev/null
  apt-get install -y -qq nodejs >/dev/null
  rm -f /tmp/nodesource_setup.sh
fi
node_ok || fail "Не удалось установить Node.js 22.12+"
ok "Node.js $(node -v), PostgreSQL $(psql --version | awk '{print $3}')"

# Подкачка: на сервере с 512 МБ памяти защищает от остановки при пиковой нагрузке
if [ "$(swapon --noheadings 2>/dev/null | wc -l)" -eq 0 ] && [ ! -e /swapfile ]; then
  if (fallocate -l 1G /swapfile 2>/dev/null || dd if=/dev/zero of=/swapfile bs=1M count=1024 status=none) \
     && chmod 600 /swapfile && mkswap /swapfile >/dev/null && swapon /swapfile; then
    grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
    ok "Подкачка 1 ГБ включена"
  else
    rm -f /swapfile
  fi
fi

# ── 3. База данных ────────────────────────────────────────────────────────────
say "3/8 База данных"
PGVER="$(ls /etc/postgresql | sort -V | tail -1)"
PGCONF="/etc/postgresql/$PGVER/main/conf.d/bazar-tm.conf"
if [ ! -f "$PGCONF" ]; then
  # Настройки для маленького сервера: база берёт около 60 МБ памяти
  cat > "$PGCONF" <<'EOF'
shared_buffers = 48MB
effective_cache_size = 128MB
work_mem = 2MB
maintenance_work_mem = 32MB
max_connections = 30
EOF
  systemctl restart postgresql
fi
systemctl enable --quiet postgresql
DB_PASSWORD=""
if [ -f "$ENVF" ]; then
  DB_PASSWORD="$(sed -n 's#^DATABASE_URL=postgresql://bazar:\([^@]*\)@.*#\1#p' "$ENVF")"
fi
[ -n "$DB_PASSWORD" ] || DB_PASSWORD="$(openssl rand -hex 24)"
# The password goes through stdin, not the command line (other processes can't see it).
if runuser -u postgres -- psql -tAc "SELECT 1 FROM pg_roles WHERE rolname='bazar'" | grep -q 1; then
  printf "ALTER ROLE bazar WITH LOGIN PASSWORD '%s';\n" "$DB_PASSWORD" | runuser -u postgres -- psql -q
else
  printf "CREATE ROLE bazar WITH LOGIN PASSWORD '%s';\n" "$DB_PASSWORD" | runuser -u postgres -- psql -q
fi
runuser -u postgres -- psql -tAc "SELECT 1 FROM pg_database WHERE datname='bazar'" | grep -q 1 \
  || runuser -u postgres -- createdb -O bazar bazar
ok "База bazar готова"

# ── 4. Пользователь, папки, настройки ─────────────────────────────────────────
say "4/8 Папки и настройки"
id -u bazar >/dev/null 2>&1 || useradd --system --home-dir "$DATA" --shell /usr/sbin/nologin bazar
mkdir -p "$APP/releases" "$MEDIA" "$PUBLIC" "$CHAT_MEDIA"
chown bazar:bazar "$MEDIA" "$CHAT_MEDIA"
chmod 755 "$DATA" "$MEDIA" "$PUBLIC"
chmod 700 "$CHAT_MEDIA"
if [ ! -f "$ENVF" ]; then
  umask 077
  cat > "$ENVF" <<EOF
NODE_ENV=production
HOST=127.0.0.1
PORT=$PORT
DATABASE_URL=postgresql://bazar:$DB_PASSWORD@127.0.0.1:5432/bazar
JWT_SECRET=$(openssl rand -base64 48 | tr -d '\n')
MEDIA_DIR=$MEDIA
SERVE_MEDIA=false
MIGRATE_ON_START=true
CORS_ORIGINS=
GOOGLE_CLIENT_IDS=
EOF
  umask 022
  ok "Настройки и секретные ключи созданы: $ENVF (только для root)"
else
  ok "Настройки сохранены с прошлой установки"
fi
chmod 600 "$ENVF"
# setenv KEY VALUE — заменить или добавить строку настроек; setdefault — только если её ещё нет
setenv() { if grep -q "^$1=" "$ENVF"; then sed -i "s#^$1=.*#$1=$2#" "$ENVF"; else printf '%s=%s\n' "$1" "$2" >> "$ENVF"; fi; }
setdefault() { grep -q "^$1=" "$ENVF" || printf '%s=%s\n' "$1" "$2" >> "$ENVF"; }
setenv CHAT_MEDIA_DIR "$CHAT_MEDIA"
# Одновременных соединений чата: на сервере с 512 МБ памяти хватит 500
setdefault WS_MAX_CONNECTIONS 500

if [ "$MODE" = "firebase" ]; then
  say "Push-уведомления: подключаю Firebase"
  echo "Нужны два файла из консоли Firebase (как их получить — bazar-tm/docs/PUSH.md):"
  echo "  1) google-services.json — настройки приложения (не секрет);"
  echo "  2) ключ сервисного аккаунта (…firebase-adminsdk….json) — СЕКРЕТ, никому не пересылайте."
  paste_json() {
    echo "Откройте файл, скопируйте всё содержимое и вставьте сюда. Затем нажмите Enter и Ctrl+D:"
    cat > "$1" </dev/tty
  }
  GS="$(mktemp)"; KEYTMP="$(mktemp)"; chmod 600 "$GS" "$KEYTMP"
  echo; echo "Файл 1 из 2: google-services.json"; paste_json "$GS"
  VALUES="$(node -e '
    const j = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
    const c = (j.client || []).find((x) => x.client_info?.android_client_info?.package_name === "click.sstymmarket.bazar_tm");
    if (!c) { console.error("В файле нет Android-приложения click.sstymmarket.bazar_tm"); process.exit(1); }
    const v = {
      FIREBASE_API_KEY: c.api_key?.[0]?.current_key,
      FIREBASE_APP_ID: c.client_info?.mobilesdk_app_id,
      FIREBASE_SENDER_ID: j.project_info?.project_number,
      FIREBASE_PROJECT_ID: j.project_info?.project_id,
    };
    if (Object.values(v).some((x) => !x)) { console.error("Файл неполный"); process.exit(1); }
    for (const [k, x] of Object.entries(v)) console.log(k + "=" + x);
  ' "$GS")" || { rm -f "$GS" "$KEYTMP"; fail "Это не файл google-services.json приложения Bazar TM"; }
  PROJECT="$(printf '%s\n' "$VALUES" | sed -n 's/^FIREBASE_PROJECT_ID=//p')"
  echo; echo "Файл 2 из 2: ключ сервисного аккаунта"; paste_json "$KEYTMP"
  node -e '
    const j = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
    if (j.type !== "service_account" || !j.private_key || !j.client_email) { console.error("Это не ключ сервисного аккаунта"); process.exit(1); }
    if (j.project_id !== process.argv[2]) { console.error("Ключ от другого проекта Firebase: " + j.project_id); process.exit(1); }
  ' "$KEYTMP" "$PROJECT" || { rm -f "$GS" "$KEYTMP"; fail "Ключ не подходит, ничего не изменено"; }
  install -m 600 -o root -g root "$KEYTMP" "$FCM_KEY"
  while IFS='=' read -r k v; do [ -n "$k" ] && setenv "$k" "$v"; done <<< "$VALUES"
  rm -f "$GS" "$KEYTMP"
  ok "Firebase подключён (проект $PROJECT). Ключ: $FCM_KEY (только для root)"
fi

# ── 5. Сервер Bazar TM ────────────────────────────────────────────────────────
say "5/8 Скачиваю сервер и приложение"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
curl -fsSL "$DL/bazar-tm-server.tar.gz" -o "$TMP/server.tgz" || fail "Не удалось скачать сервер с GitHub"
REL="$APP/releases/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$REL"
tar -xzf "$TMP/server.tgz" -C "$REL"
[ -f "$REL/dist/main.js" ] || fail "В архиве сервера нет dist/main.js"
chown -R root:root "$REL"
ln -sfn "$REL" "$APP/current"
# Оставляю 3 последние версии для отката
ls -1dt "$APP"/releases/* | tail -n +4 | xargs -r rm -rf
install -m 644 "$REL/site/index.html" "$PUBLIC/index.html"
for apk in bazar-tm.apk bazar-tm-arm64.apk; do
  if curl -fsSL "$DL/$apk" -o "$TMP/$apk"; then install -m 644 "$TMP/$apk" "$PUBLIC/$apk"; else warn "Не скачался $apk"; fi
done
# Android App Links (day 9): a shop's link https://$DOMAIN/s/<code> opens the app at once when the app is signed
# by one of these keys — the owner's release key and, until the switch, the test key. Fingerprints are public.
mkdir -p "$PUBLIC/.well-known"
cat > "$PUBLIC/.well-known/assetlinks.json" <<'EOF'
[{"relation":["delegate_permission/common.handle_all_urls"],"target":{"namespace":"android_app","package_name":"click.sstymmarket.bazar_tm","sha256_cert_fingerprints":["E8:7F:DC:76:2D:71:0E:8F:7D:02:8A:47:6B:8C:E1:24:F6:FA:7B:FA:EF:86:E6:2B:31:B8:31:80:F7:65:69:97","58:7D:14:3C:91:07:D4:67:A7:D1:38:FD:0A:5C:FD:07:C0:BA:9E:46:F0:91:B2:D7:F7:C6:20:3E:9F:54:F8:20"]}}]
EOF
chmod 644 "$PUBLIC/.well-known/assetlinks.json"
ok "Версия сервера: $(basename "$REL")"

# Ключ Firebase отдаётся программе через systemd (LoadCredential): файл остаётся только у root.
PUSH_UNIT=""
if [ -f "$FCM_KEY" ]; then
  if [ "$(systemctl --version | awk 'NR==1{print $2}')" -ge 248 ] 2>/dev/null; then
    PUSH_UNIT="LoadCredential=firebase-key:$FCM_KEY
Environment=FCM_KEY_FILE=%d/firebase-key"
  else
    install -d -m 700 -o bazar -g bazar "$DATA/secrets"
    install -m 600 -o bazar -g bazar "$FCM_KEY" "$DATA/secrets/firebase-key.json"
    PUSH_UNIT="Environment=FCM_KEY_FILE=$DATA/secrets/firebase-key.json"
  fi
fi

cat > /etc/systemd/system/bazar-tm.service <<EOF
[Unit]
Description=Bazar TM API
After=network.target postgresql.service
Requires=postgresql.service

[Service]
User=bazar
Group=bazar
WorkingDirectory=$APP/current
EnvironmentFile=$ENVF
$PUSH_UNIT
ExecStart=/usr/bin/node --max-old-space-size=160 dist/main.js
Restart=always
RestartSec=3
# Защита: программа пишет только в свои папки с фото и файлами чатов, не может стать root и менять систему
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
PrivateDevices=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictSUIDSGID=true
LockPersonality=true
ReadWritePaths=$MEDIA $CHAT_MEDIA
MemoryMax=320M
TasksMax=64

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --quiet bazar-tm
systemctl restart bazar-tm
for _ in $(seq 1 30); do curl -fsS -o /dev/null "http://127.0.0.1:$PORT/api/v1/health/ready" && break; sleep 1; done
curl -fsS -o /dev/null "http://127.0.0.1:$PORT/api/v1/health/ready" || { journalctl -u bazar-tm -n 40 --no-pager; fail "Сервер Bazar TM не запустился"; }
ok "Сервер работает (127.0.0.1:$PORT)"

# ── 6. Резервные копии ────────────────────────────────────────────────────────
say "6/8 Резервные копии"
# Каждую ночь: копия базы здесь (14 дней); если настроено хранилище (режим backup) — ещё и зашифрованная копия
# базы, фото и файлов чатов там (30 дней). Тот же скрипт восстанавливает: bazar-tm-backup restore.
cat > /usr/local/sbin/bazar-tm-backup <<'BACKUP_SCRIPT'
#!/bin/bash
# Bazar TM backups. Usage: bazar-tm-backup run | list | restore [YYYYMMDD]
set -euo pipefail
DB="${BAZAR_DB:-bazar}"
LOCAL="${BAZAR_LOCAL:-/var/backups/bazar-tm}"
MEDIA="${BAZAR_MEDIA:-/var/lib/bazar-tm/media}"
CHAT="${BAZAR_CHAT_MEDIA:-/var/lib/bazar-tm/chat-media}"
SERVICE="${BAZAR_SERVICE-bazar-tm}"
export RCLONE_CONFIG="${RCLONE_CONFIG:-/etc/bazar-tm/rclone.conf}"
REMOTE=bazar-backup:
KEEP_DAYS=30
as_pg() { runuser -u postgres -- "$@"; }
offsite() { [ -s "$RCLONE_CONFIG" ] && command -v rclone >/dev/null; }
need_offsite() { offsite || { echo "Облачные копии не настроены: bash bazar-install.sh backup" >&2; exit 1; }; }

case "${1:-run}" in
run)
  mkdir -p "$LOCAL"; chmod 700 "$LOCAL"
  day="$(date +%Y%m%d)"
  f="$LOCAL/bazar-$day.sql.gz"
  as_pg pg_dump "$DB" | gzip > "$f.tmp"
  mv "$f.tmp" "$f"; chmod 600 "$f"
  find "$LOCAL" -name 'bazar-*.sql.gz' -mtime +14 -delete
  if offsite; then
    # Encrypted on this server before it leaves (rclone crypt): the storage sees only noise.
    rclone copy "$f" "${REMOTE}db" --quiet
    # Photos and chat files: only what changed; deleted or replaced files wait 30 days in old/<day>.
    rclone sync "$MEDIA" "${REMOTE}media" --backup-dir "${REMOTE}old/$day/media" --quiet
    rclone sync "$CHAT" "${REMOTE}chat-media" --backup-dir "${REMOTE}old/$day/chat-media" --quiet
    rclone delete "${REMOTE}db" --min-age "${KEEP_DAYS}d" --quiet
    cutoff="$(date -d "-$KEEP_DAYS days" +%Y%m%d)"
    for d in $(rclone lsf --dirs-only "${REMOTE}old" 2>/dev/null | tr -d /); do
      if [[ "$d" < "$cutoff" ]]; then rclone purge "${REMOTE}old/$d" --quiet; fi
    done
    echo "$(date '+%F %T') копия отправлена в хранилище" >> "$LOCAL/offsite.log"
  fi
  ;;
list)
  need_offsite
  rclone lsl "${REMOTE}db" | sort -k4
  ;;
restore)
  need_offsite
  if [ -n "${2:-}" ]; then name="bazar-$2.sql.gz"; else name="$(rclone lsf "${REMOTE}db" | sort | tail -1)"; fi
  [ -n "$name" ] || { echo "В хранилище нет копий базы" >&2; exit 1; }
  tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
  rclone copy "${REMOTE}db/$name" "$tmp" --quiet
  [ -s "$tmp/$name" ] || { echo "Копия $name не найдена" >&2; exit 1; }
  gunzip -t "$tmp/$name"
  echo "Восстанавливаю базу из $name…"
  if [ -n "$SERVICE" ]; then systemctl stop "$SERVICE"; fi
  # The database belongs to the program's own user, so its next updates can add tables.
  owner="$(as_pg psql -tAc "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname = '$DB'")"
  [ -n "$owner" ] || owner="$(as_pg psql -tAc "SELECT rolname FROM pg_roles WHERE rolname = 'bazar'")"
  new="${DB}_restoring"
  as_pg dropdb --if-exists "$new"
  as_pg createdb ${owner:+-O "$owner"} "$new"
  gunzip -c "$tmp/$name" | as_pg psql -q -v ON_ERROR_STOP=1 -d "$new" > /dev/null
  if [ -n "$(as_pg psql -tAc "SELECT 1 FROM pg_database WHERE datname = '$DB'")" ]; then
    old="${DB}_before_restore_$(date +%Y%m%d%H%M)"
    as_pg psql -q -c "ALTER DATABASE \"$DB\" RENAME TO \"$old\""
    echo "Прежняя база не удалена, она переименована в $old"
  fi
  as_pg psql -q -c "ALTER DATABASE \"$new\" RENAME TO \"$DB\""
  echo "Возвращаю фото и файлы чатов…"
  mkdir -p "$MEDIA" "$CHAT"
  rclone copy "${REMOTE}media" "$MEDIA" --quiet
  rclone copy "${REMOTE}chat-media" "$CHAT" --quiet
  if id bazar > /dev/null 2>&1; then chown -R bazar:bazar "$MEDIA" "$CHAT"; fi
  if [ -n "$SERVICE" ]; then systemctl start "$SERVICE"; fi
  echo "Готово: база ($name), фото и файлы чатов восстановлены."
  ;;
*)
  echo "bazar-tm-backup run | list | restore [ГГГГММДД]" >&2; exit 2
  ;;
esac
BACKUP_SCRIPT
chmod 700 /usr/local/sbin/bazar-tm-backup
mkdir -p /var/backups/bazar-tm
chmod 700 /var/backups/bazar-tm
printf '#!/bin/sh\nexec /usr/local/sbin/bazar-tm-backup run\n' > /etc/cron.daily/bazar-tm-backup
chmod 755 /etc/cron.daily/bazar-tm-backup
RCLONE_CONF=$ETC/rclone.conf

if [ "$MODE" = "backup" ] || [ "$MODE" = "restore" ]; then
  command -v rclone >/dev/null || apt-get install -y -qq rclone >/dev/null
  if [ "$MODE" = "restore" ] || [ ! -s "$RCLONE_CONF" ]; then
    echo "Нужны данные облачного хранилища (как их получить — bazar-tm/docs/BACKUP.md)."
    read -rp "Адрес S3 (endpoint), например s3.eu-central-003.backblazeb2.com: " S3_ENDPOINT </dev/tty
    read -rp "Название корзины (bucket): " S3_BUCKET </dev/tty
    read -rp "Ключ (keyID): " S3_KEY </dev/tty
    read -rsp "Секрет ключа (applicationKey, при вводе не виден): " S3_SECRET </dev/tty; echo
    if [ "$MODE" = "restore" ]; then
      read -rsp "Пароль шифрования копий (его показали при настройке копий): " BK_PASS </dev/tty; echo
    else
      BK_PASS="$(openssl rand -base64 48 | tr -dc 'A-Za-z0-9' | cut -c1-24)"
    fi
    CONF_TMP="$(mktemp)"; chmod 600 "$CONF_TMP"
    cat > "$CONF_TMP" <<EOF
[bazar-store]
type = s3
provider = Other
endpoint = $S3_ENDPOINT
access_key_id = $S3_KEY
secret_access_key = $S3_SECRET
acl = private
no_check_bucket = true

[bazar-backup]
type = crypt
remote = bazar-store:$S3_BUCKET/bazar-tm
password = $(rclone obscure "$BK_PASS")
EOF
    rclone --config "$CONF_TMP" lsf "bazar-store:$S3_BUCKET" > /dev/null 2>&1 \
      || { rm -f "$CONF_TMP"; fail "Хранилище не отвечает или ключ не подходит: проверьте адрес, корзину и ключи"; }
    mv "$CONF_TMP" "$RCLONE_CONF"
    if [ "$MODE" = "backup" ]; then
      printf '\n\033[1;33m  ПАРОЛЬ ШИФРОВАНИЯ КОПИЙ:  %s\033[0m\n' "$BK_PASS"
      echo "  Запишите его на бумагу и сохраните. Без него копии не открыть, даже с доступом к хранилищу."
      read -rp "  Записали? Нажмите Enter… " _ </dev/tty
    fi
  fi
  if [ "$MODE" = "backup" ]; then
    /usr/local/sbin/bazar-tm-backup run
    ok "Первая копия отправлена в хранилище; дальше — каждую ночь"
  else
    /usr/local/sbin/bazar-tm-backup restore
    ok "База, фото и файлы чатов восстановлены из хранилища"
  fi
fi
if [ -s "$RCLONE_CONF" ]; then ok "Копии: здесь 14 дней, в облачном хранилище 30 дней (зашифрованы)"
else ok "Копии: /var/backups/bazar-tm (14 дней). Облачные копии: bash bazar-install.sh backup"; fi

# ── 7. nginx и HTTPS ──────────────────────────────────────────────────────────
say "7/8 Адрес https://$DOMAIN"
CERT="/etc/letsencrypt/live/$DOMAIN/fullchain.pem"
mkdir -p /var/www/html /etc/nginx/snippets
# Edge flood protection. Zones must live in the http context, so they go in conf.d (included there).
# The API location references them; the server itself still enforces per-user limits inside Node.
cat > /etc/nginx/conf.d/bazar-tm-limits.conf <<'EOF'
# Bazar TM flood protection (created by deploy/install.sh). Raise the rates for a bigger server.
# Keyed on the real TCP address ($binary_remote_addr), which a client cannot fake, not on a header.
limit_req_zone $binary_remote_addr zone=bazar_api:10m rate=20r/s;
# Sign-in and registration are costly (slow password hashing): far tighter, 1/s per address.
limit_req_zone $binary_remote_addr zone=bazar_auth:10m rate=1r/s;
limit_conn_zone $binary_remote_addr zone=bazar_conn:10m;
limit_req_status 429;
limit_conn_status 429;
# Do not tell the world which nginx version runs here (day 9 security pass).
server_tokens off;
EOF
HTTP_BLOCK="server {
    listen 80;
    listen [::]:80;
    server_name $DOMAIN www.$DOMAIN;
    location /.well-known/acme-challenge/ { root /var/www/html; }
    location / { return 301 https://\$host\$request_uri; }
}"
if [ ! -f "$CERT" ]; then
  warn "Сертификата для $DOMAIN нет — получаю в Let's Encrypt"
  apt-get install -y -qq certbot >/dev/null
  printf '%s\n' "$HTTP_BLOCK" > "$SITE"
  ln -sf "$SITE" /etc/nginx/sites-enabled/bazar-tm
  nginx -t 2>/dev/null && systemctl reload nginx
  certbot certonly --webroot -w /var/www/html -d "$DOMAIN" --non-interactive --agree-tos --register-unsafely-without-email \
    || fail "Не удалось получить сертификат: проверьте, что $DOMAIN указывает на этот сервер"
fi
[ -f /etc/letsencrypt/options-ssl-nginx.conf ] && SSL_OPTS="include /etc/letsencrypt/options-ssl-nginx.conf;" || SSL_OPTS="ssl_protocols TLSv1.2 TLSv1.3;"
[ -f /etc/letsencrypt/ssl-dhparams.pem ] && DH="ssl_dhparam /etc/letsencrypt/ssl-dhparams.pem;" || DH=""
cat > "$SITE.new" <<EOF
# Bazar TM (создано bazar-tm/deploy/install.sh)
$HTTP_BLOCK
server {
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name $DOMAIN www.$DOMAIN;
    ssl_certificate $CERT;
    ssl_certificate_key /etc/letsencrypt/live/$DOMAIN/privkey.pem;
    $SSL_OPTS
    $DH
    add_header Strict-Transport-Security "max-age=31536000" always;
    client_max_body_size 9m;
    # Too many open connections from one address is usually an attack, not a shopper.
    limit_conn bazar_conn 40;
    # Slow-attack (slowloris) protection: a client that sends its request very slowly to hold the
    # connection open is dropped instead of tying the server up.
    client_header_timeout 10s;
    client_body_timeout 30s;
    send_timeout 20s;
    keepalive_timeout 30s;
    keepalive_requests 500;
    reset_timedout_connection on;
    large_client_header_buffers 4 8k;
    gzip on;
    gzip_comp_level 5;
    gzip_min_length 1024;
    gzip_types application/json text/css application/javascript image/svg+xml;
    root $PUBLIC;
    index index.html;

    # Чат в реальном времени (WebSocket): соединение живёт долго, сервер проверяет его каждые 30 секунд
    location = /api/v1/ws {
        limit_req zone=bazar_api burst=20 nodelay;
        proxy_pass http://127.0.0.1:$PORT;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header X-Client-Port \$remote_port;
        proxy_read_timeout 90s;
        proxy_send_timeout 90s;
    }
    # Видео и голосовые в чат: до 30 МБ; на медленной сети загрузка идёт долго
    location ~ ^/api/v1/chats/[0-9a-f-]+/media\$ {
        client_max_body_size 31m;
        client_body_timeout 120s;
        limit_req zone=bazar_api burst=100 nodelay;
        proxy_pass http://127.0.0.1:$PORT;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header X-Client-Port \$remote_port;
        proxy_read_timeout 120s;
        proxy_send_timeout 120s;
    }
    # Ссылка и QR-код магазина (/s/<код>): страница магазина с кнопками «Открыть» и «Скачать».
    location /s/ {
        limit_req zone=bazar_api burst=20 nodelay;
        proxy_pass http://127.0.0.1:$PORT;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header X-Client-Port \$remote_port;
    }
    # Вход и регистрация: очень дорогие (медленная проверка пароля). Поток сюда режется жёстко,
    # ещё до сервера; настоящему человеку хватает нескольких попыток в минуту.
    location ^~ /api/v1/auth/ {
        limit_req zone=bazar_auth burst=10 nodelay;
        proxy_pass http://127.0.0.1:$PORT;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header X-Client-Port \$remote_port;
    }
    location /api/v1/ {
        # Burst absorbs normal bursts (opening the app loads several things at once); a sustained
        # flood is slowed to 20 req/s per address (many phones can share one operator address).
        limit_req zone=bazar_api burst=100 nodelay;
        proxy_pass http://127.0.0.1:$PORT;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header X-Client-Port \$remote_port;
        proxy_read_timeout 60s;
        proxy_send_timeout 120s;
    }
    # Фото товаров: имена случайные и не меняются, телефоны могут хранить их долго
    location /bazar-media/ {
        alias $MEDIA/;
        # A location with its own add_header loses the server's ones: HSTS is repeated here.
        add_header Strict-Transport-Security "max-age=31536000" always;
        add_header Cache-Control "public, max-age=2592000, immutable";
        add_header X-Content-Type-Options nosniff;
        types { image/webp webp; }
        default_type application/octet-stream;
    }
    location ~ ^/bazar-tm(-arm64)?\.apk\$ {
        types { }
        default_type application/vnd.android.package-archive;
        add_header Strict-Transport-Security "max-age=31536000" always;
        add_header X-Content-Type-Options nosniff;
        add_header Content-Disposition "attachment";
    }
    location / {
        try_files \$uri \$uri/ /index.html;
        add_header Strict-Transport-Security "max-age=31536000" always;
        add_header X-Content-Type-Options nosniff always;
        add_header X-Frame-Options DENY always;
        add_header Referrer-Policy no-referrer always;
    }

    # Админка VPN Python (/admin и её файлы) — как было у SystemMarket
    include /etc/nginx/snippets/systemmarket-*.conf;
}
EOF
BACKUP="$(mktemp -d)"
cp -a /etc/nginx/sites-enabled/. "$BACKUP/" 2>/dev/null || true
mv "$SITE.new" "$SITE"
ln -sf "$SITE" /etc/nginx/sites-enabled/bazar-tm
rm -f /etc/nginx/sites-enabled/default
if nginx -t 2>/dev/null; then
  systemctl reload nginx
else
  nginx -t || true
  rm -f /etc/nginx/sites-enabled/*
  cp -a "$BACKUP/." /etc/nginx/sites-enabled/
  systemctl reload nginx || true
  fail "Ошибка в настройке nginx — вернул как было"
fi
ok "nginx настроен"

check() {
  local code
  code="$(curl -sk -o /dev/null -w '%{http_code}' --resolve "$1:443:127.0.0.1" "https://$1$2" || true)"
  if [ "$code" = "$3" ]; then ok "https://$1$2 — работает"; else warn "https://$1$2 — ответ $code (ожидался $3)"; fi
}
check "$DOMAIN" "/" 200
check "$DOMAIN" "/api/v1/health/ready" 200
check "$DOMAIN" "/bazar-tm.apk" 200
[ -f /etc/nginx/snippets/systemmarket-vpn-admin.conf ] && check "$DOMAIN" "/admin" 200
WS_CODE="$(curl -sk -o /dev/null -w '%{http_code}' --max-time 3 --http1.1 --resolve "$DOMAIN:443:127.0.0.1" \
  -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: QmF6YXJUTVdzQ2hlY2sxMg==' \
  "https://$DOMAIN/api/v1/ws" || true)"
if [ "$WS_CODE" = "101" ]; then ok "Чат в реальном времени (WebSocket) — работает"; else warn "WebSocket ответил $WS_CODE (ожидался 101)"; fi

# ── 8. Аккаунт владельца ──────────────────────────────────────────────────────
say "8/8 Аккаунт владельца площадки"
if runuser -u postgres -- psql -d bazar -tAc "SELECT 1 FROM users WHERE role='owner' LIMIT 1" | grep -q 1; then
  ok "Владелец уже есть"
else
  echo "Создадим ваш аккаунт: с ним вы входите в приложение как владелец."
  # The database password goes in the environment, not the command line, so `ps` does not show it.
  DATABASE_URL="$(sed -n 's/^DATABASE_URL=//p' "$ENVF")" runuser -u bazar -- \
    node "$APP/current/dist/cli/create-owner.js" </dev/tty || warn "Владелец не создан. Повторить: bash bazar-install.sh"
fi

printf '\n\033[1;32m════════════════════════════════════════════════\033[0m\n'
printf '  Сайт и приложение:  \033[1mhttps://%s/\033[0m\n' "$DOMAIN"
printf '  APK для Android:    \033[1mhttps://%s/bazar-tm.apk\033[0m\n' "$DOMAIN"
printf '  Сервер (API):       https://%s/api/v1/health\n' "$DOMAIN"
if [ -f "$FCM_KEY" ]; then
  printf '  Push-уведомления:   включены (Firebase)\n'
else
  printf '  Push-уведомления:   выключены — включить: bash bazar-install.sh firebase (см. docs/PUSH.md)\n'
fi
if [ -s "$RCLONE_CONF" ]; then
  printf '  Копии в облаке:     включены, каждую ночь (восстановить: bash bazar-install.sh restore)\n'
else
  printf '  Копии в облаке:     выключены — включить: bash bazar-install.sh backup (см. docs/BACKUP.md)\n'
fi
printf '\033[1;32m════════════════════════════════════════════════\033[0m\n'
echo "Обновить: снова запустите  bash bazar-install.sh"
echo "Логи:     journalctl -u bazar-tm -f"
