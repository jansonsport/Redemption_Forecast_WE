#!/bin/bash
# Switch the local dashboard between the original and test databases.
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PORT="${FUND_DASHBOARD_PORT:-8501}"

case "${1:-}" in
  original) DATABASE="$PROJECT_DIR/data/clean/fund_analytics.duckdb" ;;
  test) DATABASE="${FUND_TEST_DB:-$PROJECT_DIR/data/clean/flexible_test.duckdb}" ;;
  *)
    echo "Usage: $0 original|test"
    echo "Optional: FUND_TEST_DB=/path/to/test.duckdb FUND_DASHBOARD_PORT=8501"
    exit 1
    ;;
esac

if [[ "$DATABASE" != /* ]]; then
  DATABASE="$PWD/$DATABASE"
fi
if [[ ! -f "$DATABASE" ]]; then
  echo "Database not found: $DATABASE" >&2
  exit 1
fi
if [[ ! -x "$PROJECT_DIR/venv/bin/python" ]]; then
  echo "Project Python environment not found: $PROJECT_DIR/venv/bin/python" >&2
  exit 1
fi
if [[ ! "$PORT" =~ ^[0-9]{1,5}$ ]] || (( 10#$PORT < 1 || 10#$PORT > 65535 )); then
  echo "Invalid port: $PORT" >&2
  exit 1
fi
PORT=$((10#$PORT))
if ! command -v lsof >/dev/null 2>&1; then
  echo "Install lsof to check whether port $PORT is in use." >&2
  exit 1
fi

# Only replace a Streamlit dashboard launched from this project.
PIDS="$(lsof -nP -tiTCP:"$PORT" -sTCP:LISTEN || true)"
for PID in $PIDS; do
  COMMAND="$(ps -p "$PID" -o command=)"
  PROCESS_DIR="$(lsof -a -p "$PID" -d cwd -Fn | sed -n 's/^n//p')"
  if [[ "$COMMAND " != *" -m streamlit run app.py "* || "$PROCESS_DIR" != "$PROJECT_DIR" ]]; then
    echo "Port $PORT belongs to another process (PID $PID); leaving it running." >&2
    exit 1
  fi
done
for PID in $PIDS; do
  kill -TERM "$PID"
done
if [[ -n "$PIDS" ]]; then
  for ((ATTEMPT=0; ATTEMPT<50; ATTEMPT++)); do
    if ! lsof -nP -tiTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
      break
    fi
    sleep 0.2
  done
  if lsof -nP -tiTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
    echo "Port $PORT is still busy; retry after the previous server stops." >&2
    exit 1
  fi
fi

cd "$PROJECT_DIR"
export FUND_ANALYTICS_DB="$DATABASE"
echo "Database: $DATABASE"
echo "Dashboard: http://127.0.0.1:$PORT"
echo "Press Ctrl+C to stop."
exec "$PROJECT_DIR/venv/bin/python" -m streamlit run app.py \
  --server.headless true --server.address 127.0.0.1 --server.port "$PORT"
