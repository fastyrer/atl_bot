#!/usr/bin/env bash
set -euo pipefail

LOG=".cloudflared.log"
PID=".cloudflared.pid"

# Остановим предыдущий, если есть
if [[ -f "$PID" ]] && kill -0 "$(cat "$PID")" 2>/dev/null; then
  kill "$(cat "$PID")" || true
  sleep 1
fi

echo "▶️  Стартуем cloudflared к http://localhost:8080 (HTTP/1.1)…"
# ВАЖНО: --protocol http2 отключает QUIC на клиенте; добавим ещё --ha-connections 2
# На некоторых сетях помогает и --edge-ip-version auto
nohup cloudflared tunnel \
  --url http://127.0.0.1:8080 \
  --protocol http2 \
  --ha-connections 2 \
  --edge-ip-version auto \
  >"$LOG" 2>&1 &

echo $! > "$PID"

# Ждём появления URL в логе
echo "⏳ Ждём URL от cloudflared…"
URL=""
for i in {1..40}; do
  sleep 0.5
  if [[ -s "$LOG" ]]; then
    URL="$(grep -oE 'https://[a-z0-9.-]+\.trycloudflare\.com' "$LOG" | tail -1 || true)"
    [[ -n "$URL" ]] && break
  fi
done

if [[ -z "$URL" ]]; then
  echo "❌ Не получили URL из $LOG"
  tail -n 60 "$LOG" || true
  exit 1
fi

echo "✅ Туннель: $URL"

# Дождёмся доступности /api/health через туннель
for i in {1..40}; do
  code="$(curl -m 3 -s -o /dev/null -w '%{http_code}' "$URL/api/health" || true)"
  [[ "$code" == "200" ]] && break
  sleep 0.5
done

if [[ "$code" != "200" ]]; then
  echo "⚠️  $URL/api/health => $code (ждали 200)"
  echo "Лог cloudflared (хвост):"
  tail -n 80 "$LOG" || true
  # не выходим: всё равно запишем URL в .env
fi

# Аккуратно перезапишем WEBAPP_URL в .env
tmp="$(mktemp)"
grep -v '^WEBAPP_URL=' .env > "$tmp" || true
printf 'WEBAPP_URL=%s\n' "$URL" >> "$tmp"
mv "$tmp" .env
echo "✅ WEBAPP_URL записан в .env ($URL)"

# Перезапуск бота (для меню-кнопки WebApp)
docker compose up -d bot >/dev/null
echo "🔁 Бот перезапущен"

echo "✅ Готово. WEBAPP_URL=$URL"
