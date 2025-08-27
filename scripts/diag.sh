#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

NGINX_PORT="${NGINX_PORT:-8080}"

ok(){   echo "✅ $*"; }
warn(){ echo "⚠️  $*"; }
fail(){ echo "❌ $*"; }

# --- env / tools ---
[[ -f .env ]] || { fail ".env не найден"; exit 1; }
ok ".env найден"

# подхватим нужные переменные
export $(grep -E '^(POSTGRES_DB|POSTGRES_USER|POSTGRES_PASSWORD|BOT_TOKEN|WEBAPP_URL)=' .env | xargs -0 -I{} printf "%s\0" {} | xargs)

command -v docker >/dev/null && ok "Docker установлен" || { fail "Docker не найден"; exit 1; }
docker compose version >/dev/null && ok "docker compose работает" || { fail "docker compose недоступен"; exit 1; }

# --- контейнеры ---
S=(postgres redis api nginx bot)
for s in "${S[@]}"; do
  if docker compose ps --services --filter status=running | grep -qx "$s"; then
    ok "$s: Up"
  else
    warn "$s не запущен"
  fi
done

# --- API напрямую ---
if curl -fsS http://127.0.0.1:8000/health >/dev/null; then
  ok "API (direct) /health = 200"
else
  fail "API (direct) /health недоступен"
fi

# --- nginx локально ---
if curl -fsS "http://127.0.0.1:${NGINX_PORT}/api/health" >/dev/null; then
  ok "nginx → /api/health = 200 (порт ${NGINX_PORT})"
else
  warn "nginx → /api/health не отвечает (порт ${NGINX_PORT})"
fi

# --- Cloudflare/Ngrok туннель ---
if [[ -n "${WEBAPP_URL:-}" ]]; then
  code_cf="$(curl -s -o /dev/null -w '%{http_code}' "$WEBAPP_URL/api/health" || true)"
  [[ "$code_cf" == "200" ]] && ok "WEBAPP_URL/api/health = 200 ($WEBAPP_URL)" || warn "WEBAPP_URL/api/health => $code_cf ($WEBAPP_URL)"
else
  warn "WEBAPP_URL не задан"
fi

# --- зависимости api внутри контейнера ---
if docker compose exec -T api python -c "import httpx, multipart; print('ok')" >/dev/null 2>&1; then
  ok "api: зависимости httpx и python-multipart найдены"
else
  fail "api: нет зависимостей httpx/python-multipart"
fi

# --- Postgres / схемы ---
if docker compose exec -T -e PGPASSWORD="$POSTGRES_PASSWORD" postgres \
  psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "select 1" >/dev/null 2>&1
then
  ok "Postgres: подключение OK"
else
  fail "Postgres: нет подключения"
fi

check_table(){ 
  if docker compose exec -T -e PGPASSWORD="$POSTGRES_PASSWORD" postgres \
    psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "\d $1" >/dev/null 2>&1
  then ok "Таблица $1 существует"; else fail "Нет таблицы $1"; fi
}
check_table users
check_table departments
check_table reports

# колонка users.full_name
if docker compose exec -T -e PGPASSWORD="$POSTGRES_PASSWORD" postgres \
  psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tAc "SELECT 1 FROM information_schema.columns WHERE table_name='users' AND column_name='full_name'" | grep -q 1
then ok "Колонка users.full_name есть"; else fail "Нет колонки users.full_name"; fi

# full_admin
admins=$(docker compose exec -T -e PGPASSWORD="$POSTGRES_PASSWORD" postgres \
  psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -F: -Atc "select id,telegram_id,phone_number from users where role='full_admin'")
if [[ -n "$admins" ]]; then
  ok "full_admin в БД:"; echo "$admins" | sed 's/:/ /g' | sed 's/^/   • /'
else
  warn "В БД нет full_admin"
fi

# департаменты с пустым tg_channel_id
empty=$(docker compose exec -T -e PGPASSWORD="$POSTGRES_PASSWORD" postgres \
  psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Atc "select slug from departments where tg_channel_id is null")
if [[ -n "$empty" ]]; then
  warn "У департаментов не задан tg_channel_id:"; echo "$empty" | sed 's/^/   • /'
else
  ok "Все департаменты имеют tg_channel_id"
fi

# Telegram getMe
GETME="$(curl -s "https://api.telegram.org/bot${BOT_TOKEN}/getMe" || true)"
if echo "$GETME" | grep -q '"ok":true'; then
  ok "Telegram getMe OK"
else
  warn "Telegram getMe не OK"
fi

# --- e2e upload ping ---
code_upl="$(curl -s -o /dev/null -w '%{http_code}' \
  -F 'telegram_id=0' -F 'report_type=text' -F 'text=_ping_' \
  "http://127.0.0.1:${NGINX_PORT}/api/webapp/upload" || true)"
[[ "$code_upl" == "404" ]] && ok "POST /api/webapp/upload (fake user) => 404 (через nginx)" || warn "POST /api/webapp/upload => $code_upl (ожидали 404)"

# итог по критическим
echo
if [[ "$code_cf" == "200" && "$code_upl" == "404" ]]; then
  ok "Готово: критических ошибок нет"
  exit 0
else
  fail "Есть предупреждения/ошибки, см. выше"
  exit 1
fi
