#!/usr/bin/env bash
set -euo pipefail
PID=".cloudflared.pid"
if [[ -f "$PID" ]] && kill -0 "$(cat "$PID")" 2>/dev/null; then
  kill "$(cat "$PID")" || true
  rm -f "$PID"
  echo "🛑 cloudflared остановлен"
else
  echo "ℹ️  cloudflared не запущен"
fi
[[ -f .cloudflared.log ]] && echo "ℹ️  Лог: .cloudflared.log"
