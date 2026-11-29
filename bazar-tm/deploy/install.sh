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
set -euo pipefail

DOMAIN="${DOMAIN:-sstymmarket.click}"
REPO="${REPO:-atasmerdanow910-cloud/chess-sitw}"
RELEASE="${RELEASE:-bazar-tm-test}"
DL="https://github.com/$REPO/releases/download/$RELEASE"
PORT=3100
APP=/opt/bazar-tm
DATA=/var/lib/bazar-tm
PUBLIC=$DATA/public
MEDIA=$DATA/media
ETC=/etc/bazar-tm
ENVF=$ETC/env
SITE=/etc/nginx/sites-available/bazar-tm
BACKUPS=/root/backups

say()  { printf '\n\033[1;36m▶ %s\033[0m\n' "$*"; }
ok()   { printf '\033[1;32m✔ %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m! %s\033[0m\n' "$*"; }
fail() { printf '\033[1;31m✘ %s\033[0m\n' "$*" >&2; exit 1; }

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
mkdir -p "$APP/releases" "$MEDIA" "$PUBLIC"
chown bazar:bazar "$MEDIA"
chmod 755 "$DATA" "$MEDIA" "$PUBLIC"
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
ok "Версия сервера: $(basename "$REL")"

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
ExecStart=/usr/bin/node --max-old-space-size=160 dist/main.js
Restart=always
RestartSec=3
# Защита: программа видит только свою папку с фото, не может стать root и менять систему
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
ReadWritePaths=$MEDIA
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

# ── 6. Ежедневная копия базы ──────────────────────────────────────────────────
say "6/8 Ежедневная резервная копия базы"
mkdir -p /var/backups/bazar-tm
chmod 700 /var/backups/bazar-tm
cat > /etc/cron.daily/bazar-tm-backup <<'EOF'
#!/bin/sh
# Копия базы Bazar TM каждый день, хранится 14 дней
set -e
f=/var/backups/bazar-tm/bazar-$(date +%Y%m%d).sql.gz
runuser -u postgres -- pg_dump bazar | gzip > "$f.tmp" && mv "$f.tmp" "$f"
chmod 600 "$f"
find /var/backups/bazar-tm -name 'bazar-*.sql.gz' -mtime +14 -delete
EOF
chmod 755 /etc/cron.daily/bazar-tm-backup
ok "Копии: /var/backups/bazar-tm (14 дней)"

# ── 7. nginx и HTTPS ──────────────────────────────────────────────────────────
say "7/8 Адрес https://$DOMAIN"
CERT="/etc/letsencrypt/live/$DOMAIN/fullchain.pem"
mkdir -p /var/www/html /etc/nginx/snippets
# Edge flood protection. Zones must live in the http context, so they go in conf.d (included there).
# The API location references them; the server itself still enforces per-user limits inside Node.
cat > /etc/nginx/conf.d/bazar-tm-limits.conf <<'EOF'
# Bazar TM flood protection (created by deploy/install.sh). Raise the rates for a bigger server.
limit_req_zone $binary_remote_addr zone=bazar_api:10m rate=15r/s;
limit_conn_zone $binary_remote_addr zone=bazar_conn:10m;
limit_req_status 429;
limit_conn_status 429;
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
    gzip on;
    gzip_comp_level 5;
    gzip_min_length 1024;
    gzip_types application/json text/css application/javascript image/svg+xml;
    root $PUBLIC;
    index index.html;

    location /api/v1/ {
        # Burst absorbs normal bursts (opening the app loads several things at once); a sustained
        # flood is slowed to 15 req/s per address. The app keeps its own per-user limits as well.
        limit_req zone=bazar_api burst=60 nodelay;
        proxy_pass http://127.0.0.1:$PORT;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_read_timeout 60s;
        proxy_send_timeout 120s;
    }
    # Фото товаров: имена случайные и не меняются, телефоны могут хранить их долго
    location /bazar-media/ {
        alias $MEDIA/;
        add_header Cache-Control "public, max-age=2592000, immutable";
        add_header X-Content-Type-Options nosniff;
        types { image/webp webp; }
        default_type application/octet-stream;
    }
    location ~ ^/bazar-tm(-arm64)?\.apk\$ {
        types { }
        default_type application/vnd.android.package-archive;
        add_header Content-Disposition "attachment";
    }
    location / { try_files \$uri \$uri/ /index.html; }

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
printf '\033[1;32m════════════════════════════════════════════════\033[0m\n'
echo "Обновить: снова запустите  bash bazar-install.sh"
echo "Логи:     journalctl -u bazar-tm -f"
