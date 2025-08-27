#!/usr/bin/env bash
set -euo pipefail

FRONT="http://127.0.0.1:8080"
LOG=".ngrok.log"
PID=".ngrok.pid"

stop_old() {
  pkill -f 'ngrok http' >/dev/null 2>&1 || true
  [ -f "$PID" ] && rm -f "$PID"
}

write_env() {
  local url="$1"
  if sed --version >/dev/null 2>&1; then
    sed -i -e "s|^WEBAPP_URL=.*|WEBAPP_URL=$url|" .env
  else
    sed -i '' -e "s|^WEBAPP_URL=.*|WEBAPP_URL=$url|" .env
  fi
}

echo "▶️  Стартуем ngrok к $FRONT …"
stop_old

ngrok http "$FRONT" --host-header=rewrite --log=stdout > "$LOG" 2>&1 & echo $! > "$PID"

URL=""
for i in $(seq 1 20); do
  sleep 1
  if curl -fsS http://127.0.0.1:4040/api/tunnels >/dev/null 2>&1; then
    URL="$(curl -s http://127.0.0.1:4040/api/tunnels | grep -o 'https://[^"]*' | head -n1 || true)"
    [ -n "$URL" ] && break
  fi
done

if [ -z "${URL:-}" ]; then
  echo "❌ Не удалось получить публичный URL от ngrok"
  echo "ℹ️  Хвост лога:"
  tail -n 100 "$LOG" || true
  exit 1
fi

echo "✅ Туннель: $URL"
write_env "$URL"

echo "🔁 Перезапускаем бота …"
docker compose up -d bot >/dev/null
echo "✅ Готово. WEBAPP_URL=$URL"

# Быстрые проверки
curl -sS "$URL/api/health" || true
echo
curl -sI "$URL" | sed -n '1p;/^[Cc]ontent-[Ss]ecurity-[Pp]olicy:/p' || true
